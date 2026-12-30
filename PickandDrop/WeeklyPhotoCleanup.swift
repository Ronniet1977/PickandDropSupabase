import Foundation
import CryptoKit

struct WeeklyPicture: Codable, Hashable {
    enum Kind: String, Codable { case pickup, delivery, receipt }
    let record: UUID
    let kind: Kind
    let path: String

    var bucket: String { kind == .receipt ? "fuel-receipts" : "ticket-photos" }

    // Some historical exports predate the owner/UUID layout. They may be
    // read, but only canonical Build 133 keys qualify for removal.
    var readable: Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return path.utf8.count <= 512 && parts.allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".." &&
            $0.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) ||
                (97...122).contains($0) || [45, 46, 95].contains($0) }
        }
    }

    var canonical: Bool {
        let parts = path.components(separatedBy: "/")
        guard parts.count == (kind == .receipt ? 2 : 3),
              let owner = UUID(uuidString: parts[0]),
              let file = parts.last, file.hasSuffix(".jpg"),
              let id = UUID(uuidString: String(file.dropLast(4))) else { return false }
        let folder = kind == .receipt ? "" : kind.rawValue + "/"
        return path.utf8.elementsEqual(
            "\(owner.uuidString.lowercased())/\(folder)\(id.uuidString.lowercased()).jpg".utf8
        )
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

struct WeeklyProof: Codable {
    let picture: WeeklyPicture
    let sha256: String
    let asset: String
    let verified: Date
    var attempted = false
}

struct WeeklyJournal {
    let url: URL

    func read() throws -> [WeeklyProof] {
        do { return try JSONDecoder().decode([WeeklyProof].self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { return [] }
    }

    func write(_ proofs: [WeeklyProof]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(proofs)
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }
}

struct WeeklyStatus: Decodable {
    let state: String
    let sha256: String?
    let reason: String?
}

@MainActor
protocol WeeklyOperations {
    func authorize() async throws
    func check() throws
    func download(_ picture: WeeklyPicture) async throws -> Data
    func save(_ data: Data, _ picture: WeeklyPicture) async throws -> String
    func verify(_ proof: WeeklyProof) async throws
    func archive(_ load: SupabaseLoad) async throws
    func archive(_ fuel: SupabaseFuel) async throws
    func status(_ picture: WeeklyPicture, _ action: String, _ hash: String?) async throws -> WeeklyStatus
    func remove(_ picture: WeeklyPicture) async throws
}

struct WeeklySummary {
    var verified = 0, loads = 0, fuel = 0, deleted = 0, recovered = 0
    var pending = Set<WeeklyPicture>()
    var retained = Set<WeeklyPicture>()
    var reasons = Set<String>()
    var interruption: String?

    func message(recoveryOnly: Bool) -> String {
        let heading = interruption.map { "Close Week interrupted. \($0)" } ?? (recoveryOnly ? "Archived photos reviewed." : "Weekly archive confirmed.")
        let next = recoveryOnly || interruption == nil
            ? "Retry Photo Cleanup processes archived records only."
            : "Review unarchived records before closing again. Retry Photo Cleanup skips active work."
        return """
        \(heading)

        Photos verified: \(verified)
        Loads archived: \(loads)
        Fuel records archived: \(fuel)
        Cloud deletions confirmed: \(deleted)
        Earlier deletions reconciled: \(recovered)
        Pictures retained (confirmed reads): \(retained.count)
        Pending cleanup: \(pending.count)

        \(reasons.sorted().joined(separator: "\n"))
        \(pending.isEmpty && interruption == nil ? "" : "Pending includes retained and unconfirmed items. \(next)")
        """
    }
}

@MainActor
struct WeeklyCleanup {
    let api: any WeeklyOperations
    let journal: WeeklyJournal

    func run(loads: [SupabaseLoad], fuel: [SupabaseFuel],
             archivedLoads: [SupabaseLoad], archivedFuel: [SupabaseFuel]) async -> WeeklySummary {
        var result = WeeklySummary()
        var pictures = [WeeklyPicture]()
        var previous = Set<WeeklyPicture>()
        var references = [String: Int]()
        for row in loads + archivedLoads {
            for (kind, path) in [(WeeklyPicture.Kind.pickup, row.pickup_photo_path),
                                 (.delivery, row.delivery_photo_path)] {
                guard let path, !path.isEmpty else { continue }
                let item = WeeklyPicture(record: row.id, kind: kind, path: path)
                pictures.append(item)
                if row.is_archived == true { previous.insert(item) }
                references[path, default: 0] += 1
            }
        }
        for row in fuel + archivedFuel {
            if let pump = row.pump_photo_path { references[pump, default: 0] += 1 }
            guard let path = row.receipt_path, !path.isEmpty else { continue }
            let item = WeeklyPicture(record: row.id, kind: .receipt, path: path)
            pictures.append(item)
            if row.is_archived == true { previous.insert(item) }
            references[path, default: 0] += 1
        }
        let batch = Set(pictures)
        result.pending = batch
        var phase = "Export incomplete. No new archive or deletion started."
        do {
            try await api.authorize()
            guard Set(loads.map(\.id)).isDisjoint(with: archivedLoads.map(\.id)),
                  Set(fuel.map(\.id)).isDisjoint(with: archivedFuel.map(\.id)),
                  result.pending.count == pictures.count else { throw URLError(.cannotParseResponse) }
            var proofs = try journal.read()
            var missing = [WeeklyPicture: String]()
            guard Set(proofs.map(\.picture)).count == proofs.count else {
                throw URLError(.cannotDecodeContentData)
            }
            // A completed server transaction can outlive a lost client response.
            for old in proofs where old.attempted && !result.pending.contains(old.picture) {
                try await api.authorize()
                result.pending.insert(old.picture)
                if let status = try? await api.status(old.picture, "inspect", old.sha256),
                   status.state == "done", status.sha256 == old.sha256 {
                    result.recovered += 1
                    result.pending.remove(old.picture)
                    proofs.removeAll { $0.picture == old.picture }
                    try journal.write(proofs)
                } else {
                    result.reasons.insert("Earlier cleanup could not be reconciled.")
                }
                try api.check()
            }

            // Global barrier: no archive, reservation or deletion in this loop.
            for item in pictures {
                try await api.authorize()
                guard item.readable else { throw URLError(.badURL) }
                let bytes: Data
                do { bytes = try await api.download(item) }
                catch {
                    try api.check()
                    // A missing file alone is never evidence of deletion.
                    guard previous.contains(item), item.canonical,
                          let status = try? await api.status(item, "inspect", nil),
                          status.state == "absent", let hash = status.sha256, hash.count == 64
                    else { throw error }
                    try api.check()
                    missing[item] = hash
                    continue
                }
                try api.check()
                result.retained.insert(item)
                let digest = WeeklyPicture.digest(bytes)
                let asset: String
                // Recheck the journal's exact album asset even if the
                // UserDefaults duplicate cache was cleared since the export.
                if let old = proofs.first(where: { $0.picture == item }) {
                    guard old.sha256 == digest else { throw URLError(.cannotDecodeContentData) }
                    try await api.verify(old)
                    asset = old.asset
                } else {
                    try api.check()
                    asset = try await api.save(bytes, item)
                }
                try api.check()
                let proof = WeeklyProof(picture: item, sha256: digest,
                                        asset: asset, verified: Date())
                proofs.removeAll { $0.picture == item }
                proofs.append(proof)
                try journal.write(proofs)
                result.verified += 1
            }
            // Revalidate the whole batch before the first archive.
            for proof in proofs where batch.contains(proof.picture) && missing[proof.picture] == nil {
                try await api.verify(proof)
                try api.check()
            }
            phase = "Review confirmed archives. No new deletion started."
            for load in loads {
                try await api.authorize()
                try await api.archive(load)
                try api.check()
                result.loads += 1
            }
            for entry in fuel {
                try await api.authorize()
                try await api.archive(entry)
                try api.check()
                result.fuel += 1
            }

            phase = "Cleanup incomplete. Unconfirmed actions remain pending."
            // Share a wait budget across the batch. A slow or absent worker
            // leaves records recoverable, without retrying an unsafe DELETE.
            var remainingWaits = 30
            for item in pictures {
                try await api.authorize()
                guard item.canonical, references[item.path] == 1 else {
                    result.reasons.insert("Shared or legacy keys are excluded from removal.")
                    continue
                }
                if let hash = missing[item] {
                    let state = try await api.status(item, "finish", hash)
                    try api.check()
                    guard state.state == "done", state.sha256 == hash else {
                        result.reasons.insert("Earlier removal still awaits confirmation.")
                        continue
                    }
                    result.recovered += 1
                } else {
                    guard let index = proofs.firstIndex(where: { $0.picture == item }) else {
                        throw URLError(.cannotDecodeContentData)
                    }
                    let proof = proofs[index]
                    try await api.verify(proof)
                    try api.check()
                    var gate: WeeklyStatus
                    do {
                        gate = try await api.status(item, "reserve", proof.sha256)
                        while gate.state == "registering", remainingWaits > 0 {
                            remainingWaits -= 1
                            try await Task.sleep(nanoseconds: 2_000_000_000)
                            try await api.authorize()
                            gate = try await api.status(item, "reserve", proof.sha256)
                        }
                    } catch {
                        try api.check()
                        result.reasons.insert("Deletion blocked. The server safety check is unavailable.")
                        break
                    }
                    try api.check()
                    if gate.state == "registering" {
                        result.reasons.insert("Registration pending. Retry photo cleanup after the registrar catches up.")
                        continue
                    }
                    guard gate.state == "reserved", gate.sha256 == proof.sha256 else {
                        result.reasons.insert(gate.reason ?? "Server could not prove exclusive ownership and immutability.")
                        continue
                    }
                    // Reservation pins the generation and blocks new links. A
                    // second hash alone would not protect against a later write.
                    let current = try await api.download(item)
                    try api.check()
                    guard WeeklyPicture.digest(current) == proof.sha256 else {
                        result.reasons.insert("Cloud content changed. Review before retrying.")
                        continue
                    }
                    try await api.verify(proof)
                    try await api.authorize()
                    let permit = try await api.status(item, "permit", proof.sha256)
                    try api.check()
                    guard permit.state == "permitted", permit.sha256 == proof.sha256 else {
                        result.reasons.insert(permit.reason ?? "Deletion authorization withheld.")
                        continue
                    }
                    proofs[index].attempted = true
                    try journal.write(proofs)
                    try api.check()
                    result.retained.remove(item)
                    try await api.remove(item)
                    try await api.authorize()
                    let end = try await api.status(item, "finish", proof.sha256)
                    try api.check()
                    guard end.state == "done", end.sha256 == proof.sha256 else {
                        result.reasons.insert("Storage removal or path update unconfirmed.")
                        continue
                    }
                    result.deleted += 1
                }
                result.pending.remove(item)
                proofs.removeAll { $0.picture == item }
                try journal.write(proofs)
            }
            try await api.authorize()
        } catch {
            result.interruption = "\(phase) \(error.localizedDescription)"
        }
        return result
    }
}

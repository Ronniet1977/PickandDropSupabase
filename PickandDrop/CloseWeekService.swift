import Foundation

@MainActor
final class CloseWeekService: WeeklyOperations {
    private static var running = false
    private let auth = SupabaseAuthManager.shared
    private let rest = SupabaseRESTManager.shared
    private let login = SupabaseAuthManager.shared.loginID
    private let user = SupabaseAuthManager.shared.currentUserID

    private init() {}

    static func close(recoveryOnly: Bool = false) async -> String {
        guard !running else { return "Close Week is already running." }
        running = true
        defer { running = false }
        let service = CloseWeekService()
        do {
            try await service.authorize()
            let loads: [SupabaseLoad] = recoveryOnly ? [] : try await LoadSupabaseManager.shared.fetchLoadsForCloseWeek()
            try service.check()
            let fuel: [SupabaseFuel] = recoveryOnly ? [] : try await FuelSupabaseManager.shared.fetchFuelForCloseWeek()
            try await service.authorize()
            let oldLoads = try await service.rest.fetchAllPages(
                table: "pickdrop_loads",
                filters: "&is_archived=eq.true&or=(pickup_photo_path.not.is.null,delivery_photo_path.not.is.null)",
                as: SupabaseLoad.self
            )
            try service.check()
            let oldFuel = try await service.rest.fetchAllPages(
                table: "pickdrop_fuel",
                filters: "&is_archived=eq.true&receipt_path=not.is.null",
                as: SupabaseFuel.self
            )
            try service.check()
            let root = try FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            let project = WeeklyPicture.digest(Data(SupabaseConfig.projectURL.utf8))
            let journal = WeeklyJournal(url: root.appendingPathComponent("CloseWeek-\(project).json"))
            let result = await WeeklyCleanup(api: service, journal: journal).run(
                loads: loads, fuel: fuel, archivedLoads: oldLoads, archivedFuel: oldFuel)
            return result.message(recoveryOnly: recoveryOnly)
        } catch {
            return "Close Week could not load all records. No new archive or deletion started. \(error.localizedDescription)"
        }
    }

    func check() throws {
        try Task.checkCancellation()
        try auth.requireLogin(login)
        guard user != nil, auth.currentUserID == user, auth.accessToken != nil else {
            throw SupabaseAuthError.server("Close Week requires the original administrator login.")
        }
    }

    func authorize() async throws {
        try check()
        try await rest.verifyAdminAccess()
        try check()
    }

    func download(_ picture: WeeklyPicture) async throws -> Data {
        try check()
        guard picture.readable else { throw URLError(.badURL) }
        if picture.kind == .receipt {
            return try await FuelReceiptStorageManager.shared.downloadReceipt(path: picture.path)
        }
        return try await TicketPhotoStorageManager.shared.downloadTicket(path: picture.path)
    }

    func save(_ data: Data, _ picture: WeeklyPicture) async throws -> String {
        try check()
        return try await PhotoAlbumManager.shared.save(data: data, sourcePath: picture.path,
            to: picture.kind == .receipt ? .fuelReceipts : .tickets)
    }

    func verify(_ proof: WeeklyProof) async throws {
        try check()
        try await PhotoAlbumManager.shared.verify(proof)
    }

    func archive(_ load: SupabaseLoad) async throws {
        try check()
        try await LoadSupabaseManager.shared.archiveVerifiedLoad(load: load)
    }

    func archive(_ fuel: SupabaseFuel) async throws {
        try check()
        try await FuelSupabaseManager.shared.archiveVerifiedFuel(entry: fuel)
    }

    func status(_ picture: WeeklyPicture, _ action: String, _ hash: String?) async throws -> WeeklyStatus {
        try check()
        guard picture.canonical else { throw URLError(.badURL) }
        let body: [String: Any] = [
            "p_action": action, "p_record": picture.record.uuidString,
            "p_kind": picture.kind.rawValue, "p_path": picture.path,
            "p_sha": hash as Any? ?? NSNull()
        ]
        let encoded = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        if action == "reserve" {
            guard let token = auth.accessToken,
                  let url = URL(string: "\(SupabaseConfig.projectURL)/functions/v1/pickdrop-reserve"),
                  url.scheme == "https" else { throw URLError(.badURL) }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                     timeoutInterval: 55)
            request.httpMethod = "POST"
            request.httpBody = encoded
            request.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let (bytes, response) = try await URLSession.shared.data(for: request, delegate: NoCleanupRedirect())
            try check()
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            data = bytes
        } else {
            data = try await rest.request(table: "rpc/pickdrop_cleanup_v2", method: "POST", body: encoded)
        }
        try check()
        return try JSONDecoder().decode(WeeklyStatus.self, from: data)
    }

    // Only the guarded workflow can construct this service. One exact key,
    // caller JWT, no service key and no automatic replay of DELETE.
    func remove(_ picture: WeeklyPicture) async throws {
        try check()
        guard picture.canonical, let token = auth.accessToken,
              let url = URL(string: "\(SupabaseConfig.projectURL)/storage/v1/object/\(picture.bucket)") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue(SupabaseConfig.anonKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["prefixes": [picture.path]])
        let response: URLResponse
        do {
            (_, response) = try await URLSession.shared.data(for: request, delegate: NoCleanupRedirect())
        } catch {
            // Recover a lost response without replaying the DELETE. The caller still
            // requires finish with the journal digest before reporting success.
            try await authorize()
            let state = try await status(picture, "inspect", nil)
            guard state.state == "absent" || state.state == "done" else { throw error }
            return
        }
        try check()
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw SupabaseAuthError.server("Removal unconfirmed. Path retained for reconciliation.")
        }
        // A 2xx is not proof. Only finish may confirm absence and clear the path.
    }
}


private final class NoCleanupRedirect: NSObject, URLSessionTaskDelegate {
    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

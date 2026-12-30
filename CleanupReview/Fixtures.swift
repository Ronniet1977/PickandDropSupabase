import Foundation

@MainActor
final class Mock: WeeklyOperations {
    enum Failure: Error { case stop }
    var mode: String
    var valid = true
    var assets = Set<String>()
    var archived = Set<UUID>()
    var absent = Set<String>()
    var hashes = [String:String]()
    var done = Set<String>()
    var removes = 0, downloads = 0, saves = 0, verifies = 0
    var reserved = Set<String>()
    init(_ mode: String) { self.mode = mode }
    func check() throws { if !valid { throw Failure.stop } }
    func authorize() async throws {
        try check()
        if mode == "driver" || (mode == "revoked" && !archived.isEmpty) { throw Failure.stop }
    }
    func download(_ p: WeeklyPicture) async throws -> Data {
        downloads += 1
        if absent.contains(p.path) || (mode == "missing" && downloads == 2) { throw Failure.stop }
        if mode == "changed" && reserved.contains(p.path) { return Data([0]) }
        if mode == "switch" { valid = false }
        return Data([1, 2, 3])
    }
    func save(_ bytes: Data, _ p: WeeklyPicture) async throws -> String {
        saves += 1
        if mode == "denied" && saves == 2 { throw Failure.stop }
        let key = p.bucket + WeeklyPicture.digest(bytes)
        assets.insert(key)
        return key
    }
    func verify(_ proof: WeeklyProof) async throws {
        verifies += 1
        guard assets.contains(proof.asset), mode != "missingAsset" else { throw Failure.stop }
    }
    func archive(_ load: SupabaseLoad) async throws { archived.insert(load.id) }
    func archive(_ fuel: SupabaseFuel) async throws {
        if mode == "partial" { throw Failure.stop }
        archived.insert(fuel.id)
    }
    func status(_ p: WeeklyPicture, _ action: String, _ hash: String?) async throws -> WeeklyStatus {
        precondition(archived.contains(p.record) && p.canonical)
        func reply(_ state: String) -> WeeklyStatus {
            WeeklyStatus(state: state, sha256: hashes[p.path], reason: nil)
        }
        switch action {
        case "inspect": return reply(done.contains(p.path) ? "done" : absent.contains(p.path) ? "absent" : "blocked")
        case "reserve":
            if mode == "unavailable" { throw Failure.stop }
            if ["ownership","sharedOutside","mutable"].contains(mode) { return reply("blocked") }
            reserved.insert(p.path)
            hashes[p.path] = hash
            return reply("reserved")
        case "permit":
            if mode == "refused" { return reply("blocked") }
            if mode == "logout" { valid = false }
            return reply("permitted")
        case "finish":
            if mode == "dbFailure" { throw Failure.stop }
            guard absent.contains(p.path) else { return reply("blocked") }
            done.insert(p.path)
            if mode == "lostFinish" { throw Failure.stop }
            return reply("done")
        default: fatalError()
        }
    }
    func remove(_ p: WeeklyPicture) async throws {
        precondition(valid && archived.contains(p.record) && reserved.contains(p.path))
        precondition(!absent.contains(p.path) && hashes[p.path] != nil)
        removes += 1
        if mode == "beforeDelete" { throw Failure.stop }
        if mode == "falseSuccess" { return }
        absent.insert(p.path)
        if mode == "lostDelete" { throw Failure.stop }
    }
}

@main struct Fixtures {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let owner = UUID().uuidString.lowercased()
        let name = UUID().uuidString.lowercased() + ".jpg"
        let pickup = owner + "/pickup/" + name
        let delivery = owner + "/delivery/" + name
        let receipt = owner + "/" + name
        let pump = owner + "/" + UUID().uuidString.lowercased() + ".jpg"
        let lid = UUID(), fid = UUID()
        func load(_ archived: Bool, _ path: String, _ second: String? = nil, id: UUID? = nil) throws -> SupabaseLoad {
            var fields: [String:Any] = ["id": (id ?? lid).uuidString, "status":"delivered",
                "is_archived":archived, "pickup_photo_path":path]
            fields["delivery_photo_path"] = second
            return try JSONDecoder().decode(SupabaseLoad.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        let fuel = try JSONDecoder().decode(SupabaseFuel.self, from: JSONSerialization.data(withJSONObject:
            ["id":fid.uuidString,"receipt_path":receipt,"pump_photo_path":pump,"is_archived":false]))
        for mode in ["driver","denied","missing","missingAsset","switch","partial","logout","changed",
                     "ownership","sharedOutside","mutable","unavailable","duplicate","shared","wrongType",
                     "traversal","beforeDelete","lostDelete","dbFailure","lostFinish","falseSuccess","corrupt","revoked","refused","pumpAlias","noProof","coldRecovery"] {
            let mock = Mock(mode)
            let journal = WeeklyJournal(url: root.appendingPathComponent(mode + ".json"))
            if mode == "corrupt" { try Data([1]).write(to: journal.url) }
            let batch = WeeklyCleanup(api: mock, journal: journal)
            let all = ["driver","denied","missing","missingAsset","switch","partial","duplicate"].contains(mode)
            let path = mode == "wrongType" ? delivery : mode == "traversal" ? "../x" : pickup
            var loads = [try load(false, path, all ? delivery : nil)]
            if mode == "shared" { loads.append(try load(false, pickup, id: UUID())) }
            if mode == "pumpAlias" {
                let both = try JSONDecoder().decode(SupabaseFuel.self, from: JSONSerialization.data(withJSONObject:
                    ["id":fid.uuidString,"receipt_path":receipt,"pump_photo_path":receipt,"is_archived":false]))
                let r = await batch.run(loads: [], fuel: [both], archivedLoads: [], archivedFuel: [])
                precondition(r.verified == 1 && r.pending.count == 1 && mock.removes == 0)
                print("PASS",mode)
                continue
            }
            if mode == "noProof" || mode == "coldRecovery" {
                mock.archived.insert(lid)
                mock.absent.insert(pickup)
                if mode == "coldRecovery" { mock.hashes[pickup] = WeeklyPicture.digest(Data([1,2,3])) }
                let r = await batch.run(loads: [], fuel: [], archivedLoads: [try load(true,pickup)], archivedFuel: [])
                precondition(mock.removes == 0 && r.recovered == (mode == "noProof" ? 0 : 1))
                precondition((r.interruption != nil) == (mode == "noProof"))
                print("PASS",mode)
                continue
            }
            let result = await batch.run(loads: loads, fuel: all ? [fuel] : [], archivedLoads: [], archivedFuel: [])
            precondition(!mock.absent.contains(pump))
            switch mode {
            case "driver","denied","missing","missingAsset","switch","traversal","corrupt":
                precondition(mock.archived.isEmpty && mock.removes == 0 && result.interruption != nil)
            case "duplicate":
                precondition(mock.assets.count == 2 && result.verified == 3 && result.deleted == 3 &&
                             result.loads == 1 && result.fuel == 1 && result.pending.isEmpty)
            case "partial":
                precondition(result.loads == 1 && result.fuel == 0 && mock.removes == 0)
                mock.mode = "normal"
                let retry = await batch.run(loads: [], fuel: [fuel], archivedLoads: [try load(true,pickup,delivery)], archivedFuel: [])
                precondition(retry.deleted == 3 && retry.loads == 0 && retry.fuel == 1)
            case "lostDelete","dbFailure","beforeDelete","lostFinish","falseSuccess":
                precondition(result.pending.count == 1 && result.deleted == 0)
                let stored = try journal.read()
                precondition(stored.first?.attempted == true)
                mock.mode = "normal"
                let retry = await WeeklyCleanup(api: mock, journal: WeeklyJournal(url: journal.url)).run(
                    loads: [], fuel: [], archivedLoads: mode == "lostFinish" ? [] : [try load(true,pickup)], archivedFuel: [])
                precondition(retry.pending.isEmpty && retry.deleted + retry.recovered == 1)
                precondition(mock.removes == (["beforeDelete","falseSuccess"].contains(mode) ? 2 : 1))
            default:
                precondition(mock.removes == 0 && !result.pending.isEmpty && result.retained.count == loads.count)
            }
            print("PASS",mode)
        }
    }
}

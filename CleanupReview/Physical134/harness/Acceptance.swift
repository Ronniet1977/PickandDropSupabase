import SwiftUI
import Photos
import CryptoKit

struct Fixture: Decodable {
    let loads: [SupabaseLoad]
    let fuel: [SupabaseFuel]
    let paths, digests: [String:String]
    static let staging = try! JSONDecoder().decode(Fixture.self, from: Data(contentsOf: Bundle.main.url(forResource:"fixture",withExtension:"json")!))
    func bytes(_ path:String) throws -> Data {
        guard let key = paths.first(where: { $0.value==path })?.key,
              ["pickup","delivery","receipt"].contains(key),
              let url = Bundle.main.url(forResource:key,withExtension:"jpg") else { throw URLError(.badURL) }
        let bytes = try Data(contentsOf:url)
        guard WeeklyPicture.digest(bytes)==digests[path] else { throw URLError(.cannotDecodeContentData) }
        return bytes
    }
}
final class SupabaseAuthManager {
    static let shared = SupabaseAuthManager()
    let loginID = UUID()
    func requireLogin(_ id:UUID) throws { guard id==loginID else {throw URLError(.cancelled)} }
}
struct TicketPhotoStorageManager {
    static let shared = Self()
    func downloadTicket(path:String) async throws -> Data {try Fixture.staging.bytes(path)}
}
struct FuelReceiptStorageManager {
    static let shared = Self()
    func downloadReceipt(path:String) async throws -> Data {try Fixture.staging.bytes(path)}
}

@main struct Acceptance: App {
    var body: some Scene { WindowGroup { Screen() } }
}

struct Screen: View {
    @State private var lines = [String]()
    @State private var started = false
    let deny = Bundle.main.bundleIdentifier!.hasSuffix(".deny")
    let fixture = Fixture.staging
    let tickets="Pick & Drop Tickets", receipts="Pick & Drop Fuel Receipts"
    let output=URL.documentsDirectory.appendingPathComponent("acceptance.txt")
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:18) {
                    Text("BUILD 134    /    STAGING").font(.caption.bold()).foregroundStyle(.secondary)
                    Text(deny ? "Choose Don’t Allow" : "Choose Full Access").font(.title.bold())
                    Text(deny ? "Confirm that all three exports are refused." : "Save two test tickets and one test receipt, then repeat the export to check for duplicates.")
                    Divider()
                    ForEach(Array(lines.enumerated()),id:\.offset) { _,line in
                        Text(line).font(.system(.footnote,design:.monospaced)).textSelection(.enabled)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(24)
            }.navigationTitle("Photos acceptance").navigationBarTitleDisplayMode(.inline)
        }.task {
            guard !started else { return }
            started=true
            UIApplication.shared.isIdleTimerDisabled=true
            defer { UIApplication.shared.isIdleTimerDisabled=false }
            do { try await test() } catch { log("FAIL \(error.localizedDescription)") }
        }
    }
    func log(_ line:String) {
        lines.append(line)
        try? lines.joined(separator:"\n").write(to:output,atomically:true,encoding:.utf8)
    }
    func check(_ condition:Bool,_ message:String) throws {
        if !condition { throw NSError(domain:"Test",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    }
    func album(_ title:String) throws -> PHAssetCollection? {
        let options=PHFetchOptions()
        options.predicate=NSPredicate(format:"title == %@",title)
        let result=PHAssetCollection.fetchAssetCollections(with:.album,subtype:.albumRegular,options:options)
        try check(result.count<=1,"Ambiguous album title \(title)")
        return result.firstObject
    }
    func count(_ title:String) throws -> Int {
        guard let a=try album(title) else {return 0}
        return PHAsset.fetchAssets(in:a,options:nil).count
    }
    func verify(_ key:String) async throws -> String {
        let path=fixture.paths[key]!
        let bytes=try fixture.bytes(path)
        let digest=fixture.digests[path]!
        let k=(key=="receipt" ? receipts : tickets)+"|"+Data(SHA256.hash(data:bytes)).base64EncodedString()
        guard let id=UserDefaults.standard.dictionary(forKey:"PickDropPhotoExportHistoryV2")?[k] as? String,
              let expected=try album(key=="receipt" ? receipts : tickets),
              let other=try album(key=="receipt" ? tickets : receipts) else { throw URLError(.fileDoesNotExist) }
        let o=PHFetchOptions()
        o.predicate=NSPredicate(format:"localIdentifier == %@",id)
        let found=PHAsset.fetchAssets(in:expected,options:o)
        try check(found.count==1 && PHAsset.fetchAssets(in:other,options:o).count==0,"Incorrect album for \(key)")
        guard let asset=found.firstObject,
              let resource=PHAssetResource.assetResources(for:asset).first(where:{$0.type == .photo}) else {throw URLError(.resourceUnavailable)}
        let dest=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".jpg")
        defer { try? FileManager.default.removeItem(at:dest) }
        try await PHAssetResourceManager.default().writeData(for:resource,toFile:dest,options:nil)
        let original=try Data(contentsOf:dest)
        try check(original==bytes && WeeklyPicture.digest(original)==digest,"Original bytes changed for \(key)")
        log("PASS \(key) • \(expected.localizedTitle ?? "") • SHA-256 \(digest)")
        return id
    }
    func export() async -> (PhotoExportResult,PhotoExportResult) {
        let a=await TicketPhotoArchiveManager.shared.saveAllTicketsToPhotos(loads:fixture.loads)
        let b=await FuelReceiptManager.shared.saveAllReceiptsToPhotos(fuelEntries:fixture.fuel)
        return (a,b)
    }
    func test() async throws {
        try check(fixture.loads.count==1 && fixture.fuel.count==1 && Set(fixture.digests.values).count==3,"Unexpected fixture")
        for p in fixture.paths.values { _=try fixture.bytes(p) }
        log("iOS \(UIDevice.current.systemVersion) • \(Date().ISO8601Format())")
        log(deny ? "Waiting for Don’t Allow" : "Waiting for Full Access")
        try await Task.sleep(nanoseconds:500_000_000)
        let state=await PHPhotoLibrary.requestAuthorization(for:.readWrite)
        log("PhotoKit status \(state.rawValue)")
        if deny {
            try check(state == .denied,"Expected denied access. No writes attempted.")
            let (a,b)=await export()
            try check(a.failed==2 && b.failed==1 && a.verified+b.verified==0 &&
                (a.failures+b.failures).allSatisfy{$0.contains("Full Photos access is required.")},
                "Unexpected denial response")
            log("PASS denied • 3 rejected • 0 saved")
            return
        }
        try check(state == .authorized,"Full Photos access needed")
        let before=[try count(tickets),try count(receipts)]
        let initial=UserDefaults.standard.dictionary(forKey:"PickDropPhotoExportHistoryV2")?.count ?? 0
        log("Album counts before \(before)")
        var prior=[String]()
        for step in 1...2 {
            let (a,b)=await export()
            try check(a.verified==2 && b.verified==1 && a.failed+b.failed==0,(a.failures+b.failures).joined(separator:" "))
            var ids=[String]()
            for key in ["pickup","delivery","receipt"] { ids.append(try await verify(key)) }
            let now=[try count(tickets),try count(receipts)]
            log("Pass \(step) counts \(now)")
            try check(Set(ids).count==3,"Assets not distinct")
            let expected=initial==0 ? [before[0]+2,before[1]+1] : before
            try check(now==expected,"Unexpected album count change")
            if step==2 {try check(prior==ids,"Repeated export returned different assets")}
            prior=ids
        }
        log("PASS repeat • same three identifiers • no extra assets")
        log("PASS complete")
    }
}

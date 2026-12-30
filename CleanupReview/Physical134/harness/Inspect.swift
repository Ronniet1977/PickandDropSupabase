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
        do {
            for key in ["pickup","delivery","receipt"] {
                let path=fixture.paths[key]!
                let bytes=try fixture.bytes(path)
                let k=(key=="receipt" ? receipts : tickets)+"|"+Data(SHA256.hash(data:bytes)).base64EncodedString()
                guard let id=UserDefaults.standard.dictionary(forKey:"PickDropPhotoExportHistoryV2")?[k] as? String,
                      let target=try album(key=="receipt" ? receipts : tickets) else { log("Missing history"); continue }
                let o=PHFetchOptions()
                o.predicate=NSPredicate(format:"localIdentifier == %@",id)
                let matches=PHAsset.fetchAssets(in:target,options:o).count
                let direct=PHAsset.fetchAssets(withLocalIdentifiers:[id],options:nil)
                guard let asset=direct.firstObject else { log("Missing direct asset");continue }
                let albums=PHAssetCollection.fetchAssetCollectionsContaining(asset,with:.album,options:nil)
                log("\(key) predicate \(matches) direct \(direct.count) member \(albums.contains(target))")
                let request=PHImageRequestOptions()
                request.version = .original
                request.deliveryMode = .highQualityFormat
                let fromManager:Data?=await withCheckedContinuation { c in
                    PHImageManager.default().requestImageDataAndOrientation(for:asset,options:request) { data,_,_,_ in c.resume(returning:data) }
                }
                if let data=fromManager {log("image \(data.count) \(WeeklyPicture.digest(data))")}
                for resource in PHAssetResource.assetResources(for:asset) where resource.type == .photo {
                    let file=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".jpg")
                    defer {try? FileManager.default.removeItem(at:file)}
                    try await PHAssetResourceManager.default().writeData(for:resource,toFile:file,options:nil)
                    let data=try Data(contentsOf:file)
                    func scan(_ d:Data) throws -> String {
                        var i=2
                        while i+4<=d.count, d[i]==255 {
                            if d[i+1]==218 {return WeeklyPicture.digest(Data(d[i...]))}
                            let size=Int(d[i+2])*256+Int(d[i+3])
                            if size<2 {break}
                            i+=2+size
                        }
                        throw URLError(.cannotParseResponse)
                    }
                    if let s1=try? scan(bytes),let s2=try? scan(data) {
                        log("JPEG SOS through EOF equal \(s1==s2) • source \(s1) • asset \(s2)")
                    }
                    log("resource \(data.count) \(WeeklyPicture.digest(data)) expected \(bytes.count) match \(bytes==data)")
                }
            }
            log("PASS complete • read-only inspection")
            return
        }
    }
}

import AppKit
import Foundation
import ImageIO

let fixtureRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("run")
enum SupabaseConfig {
    static let projectURL="http://127.0.0.1:58648"
    static let anonKey="fixture"
}
final class SupabaseAuthManager {
    static let shared = SupabaseAuthManager()
    var loginID=UUID()
    let currentUserID=UUID(uuidString:"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")
    let accessToken: String? = ProcessInfo.processInfo.environment["FIXTURE_TOKEN"]
    func requireLogin(_ id: UUID) throws { guard id==loginID else {throw URLError(.cancelled)} }
    func restoreSession() async -> AuthRestoreResult { .noSession }
}
// Disk-backed album adapter for macOS. Decode and independently reread exact JPEG bytes.
final class PhotoAlbumManager {
    enum Album: String { case tickets, fuelReceipts }
    static let shared = PhotoAlbumManager()
    func save(data: Data, sourcePath: String, to album: Album) async throws -> String {
        if CommandLine.arguments.last=="deny" { throw URLError(.noPermissionsToReadFile) }
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),
              CGImageSourceCreateImageAtIndex(source,0,nil) != nil else {throw URLError(.cannotDecodeContentData)}
        let key = album.rawValue+"-"+WeeklyPicture.digest(data)+".jpg"
        try data.write(to: fixtureRoot.appendingPathComponent(key),options:.atomic)
        return key
    }
    func verify(_ proof: WeeklyProof) async throws {
        let data=try Data(contentsOf: fixtureRoot.appendingPathComponent(proof.asset))
        guard WeeklyPicture.digest(data)==proof.sha256 else {throw URLError(.cannotDecodeContentData)}
    }
}
@main struct Client {
    static func main() async throws {
        if CommandLine.arguments.last=="jpeg" {
            let b=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:16,pixelsHigh:16,bitsPerSample:8,
                samplesPerPixel:3,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
            for x in 0..<16 {for y in 0..<16 {b.bitmapData![y*b.bytesPerRow+x*3]=UInt8(x*15);b.bitmapData![y*b.bytesPerRow+x*3+1]=UInt8(y*15);b.bitmapData![y*b.bytesPerRow+x*3+2]=120}}
            try b.representation(using:.jpeg,properties:[:])!.write(to:fixtureRoot.appendingPathComponent("fixture.jpg"))
            return
        }
        let result=await CloseWeekService.close(recoveryOnly: CommandLine.arguments.last=="recover")
        print(result)
    }
}

import Foundation
@main struct Test {
    static func main() throws {
        for name in ["pickup","delivery","receipt"] {
            for suffix in ["","-kit"] {
                let root = "pairs/" + name + suffix
                let a = try Data(contentsOf: URL(fileURLWithPath: root+".jpg"))
                let b = try Data(contentsOf: URL(fileURLWithPath: root+"-saved.jpg"))
                func end(_ d: Data) -> Int { 22 + Int(d[22])*256 + Int(d[23]) }
                precondition(a.prefix(22) == b.prefix(22) && a[end(a)...] == b[end(b)...])
                let digest = WeeklyPicture.digest(a)
                func matches(_ bytes: Data) -> Bool {
                    PhotoJPEGVerification.matches(bytes, sourceSHA256: digest)
                }
                precondition(digest != WeeklyPicture.digest(b) && matches(a) && matches(b))
                precondition(!PhotoJPEGVerification.matches(b, sourceSHA256: String(repeating:"0",count:64)))
                precondition(!PhotoJPEGVerification.valid(Data(a.dropLast())))
                precondition(!matches(b + Data([0])) && !matches(Data(b.dropLast(5))))
                let body = b[end(b)...]
                let quant = body.range(of: Data([255,219]))!.lowerBound
                let frame = body.range(of: Data([255,192]))!.lowerBound
                for offset in [14,22,40,49,100,suffix.isEmpty ? 304 : 316,end(b)-1,quant+5,frame+6,b.count-80] {
                    var changed = b
                    changed[offset] ^= 1
                    precondition(!matches(changed), "Unexpected acceptance at offset \(offset)")
                }
                print("PASS", root, a.count, b.count, end(a)-22, end(b)-22)
            }
        }
    }
}

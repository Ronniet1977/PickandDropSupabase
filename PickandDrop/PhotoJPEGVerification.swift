import Foundation
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

/// PhotoKit-only equivalence. No canonical hashes are sent to Storage or used
/// as export proofs. Reconstruct the input and require its *entire* SHA-256.
enum PhotoJPEGVerification {
    private struct Frame {
        let width: Int
        let height: Int
    }

    static func valid(_ bytes: Data) -> Bool {
        guard let frame = frame(bytes) else { return false }
        return decoded(bytes, frame) != nil
    }

    static func matches(_ original: Data, sourceSHA256: String) -> Bool {
        guard let dimensions = frame(original) else { return false }
        if WeeklyPicture.digest(original) == sourceSHA256 {
            return decoded(original, dimensions) != nil
        }
        guard let source = restoringSource(original, dimensions),
              WeeklyPicture.digest(source) == sourceSHA256,
              let first = decoded(source, dimensions),
              let second = decoded(original, dimensions) else { return false }
        // Additional check against a change in rendered color interpretation.
        guard let pixels = renderedDigest(first) else { return false }
        return pixels == renderedDigest(second)
    }

    private static func decoded(_ data: Data, _ size: Frame) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
              CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
              image.width == size.width, image.height == size.height else { return nil }
        return image
    }

    private static func renderedDigest(_ image: CGImage) -> SHA256.Digest? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let buffer = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return withExtendedLifetime(context) { SHA256.hash(data: Data(bytesNoCopy: buffer, count: context.bytesPerRow * image.height,
                                      deallocator: .none)) }
    }

    private static func word(_ d: Data, _ i: Int) -> Int {
        (Int(d[i]) << 8) | Int(d[i + 1])
    }

    // Reject truncated streams, invalid segment bounds, missing tables/scan,
    // a second image or trailing bytes. ImageIO must independently decode it.
    private static func frame(_ d: Data, thumbnail: Bool = false) -> Frame? {
        guard d.startIndex == 0, d.count >= 12, d.count <= 32 * 1024 * 1024,
              word(d, 0) == 0xffd8, word(d, d.count - 2) == 0xffd9 else { return nil }
        var i = 2
        var size: Frame?
        var hasTables = false, hasCodes = false, scanned = false, exif = false
        while i + 1 < d.count {
            guard d[i] == 0xff else { return nil }
            let marker = d[i + 1]
            i += 2
            if marker == 0xd9 { return scanned && i == d.count ? size : nil }
            guard i + 2 <= d.count else { return nil }
            let length = word(d, i)
            guard length >= 2, i + length <= d.count else { return nil }
            let end = i + length
            switch marker {
            case 0xc0, 0xc2:
                guard size == nil, length >= 11, d[i+2] == 8,
                      length == 8 + 3 * Int(d[i+7]) else { return nil }
                let h = word(d, i+3), w = word(d, i+5)
                guard w > 0, h > 0, w * h <= 50_000_000 else { return nil }
                size = Frame(width: w, height: h)
            case 0xdb: guard length >= 67 else { return nil }; hasTables = true
            case 0xc4: guard length >= 20 else { return nil }; hasCodes = true
            case 0xdd: guard length == 4 else { return nil }
            case 0xe0...0xef, 0xfe:
                guard !thumbnail, !scanned else { return nil }
                if marker == 0xe1, d[(i+2)..<end].starts(with: exifSignature) {
                    guard !exif else { return nil }
                    exif = true
                }
            case 0xda:
                guard size != nil, hasTables, hasCodes, length >= 8,
                      length == 6 + 2 * Int(d[i+2]) else { return nil }
                scanned = true
                i = end
                while i + 1 < d.count {
                    if d[i] != 0xff { i += 1; continue }
                    let next = d[i+1]
                    if next == 0 || (0xd0...0xd7).contains(next) { i += 2; continue }
                    break
                }
                guard i > end else { return nil }
                continue
            default: return nil
            }
            i = end
        }
        return nil
    }

    private static let exifSignature = Data("Exif\0\0".utf8)
    private static let tiff = exifSignature + Data([0x4d,0x4d,0,42,0,0,0,8])

    // Build the two observed big-endian ImageIO layouts rather than skipping
    // an arbitrary APP1. Every tag, type, count, offset and padding byte must match.
    private struct Directory {
        var bytes = PhotoJPEGVerification.tiff
        mutating func short(_ value: Int) {
            bytes.append(UInt8(truncatingIfNeeded: value >> 8))
            bytes.append(UInt8(truncatingIfNeeded: value))
        }
        mutating func long(_ value: Int) {
            short(value >> 16)
            short(value)
        }
        mutating func tag(_ id: Int, _ type: Int, _ value: Int) {
            short(id)
            short(type)
            long(type == 7 ? 4 : 1)
            long(type == 3 ? value << 16 : value)
        }
        mutating func resolution(_ x: Int, _ y: Int) {
            tag(0x011a,5,x)
            tag(0x011b,5,y)
            tag(0x0128,3,2)
        }
        mutating func dimensions(_ size: Frame) {
            tag(0xa002,4,size.width)
            tag(0xa003,4,size.height)
        }
    }

    private static func restoringSource(_ d: Data, _ size: Frame) -> Data? {
        // Only the observed JFIF 1.01 prefix, immediately followed by EXIF.
        guard d.count > 318, d.starts(with: [0xff,0xd8,0xff,0xe0,0,16,74,70,73,70,0,1,1,0]),
              word(d,18) == 0, word(d,20) == 0xffe1 else { return nil }
        let end = 22 + word(d,22)
        let hasOrientation = word(d,38) == 6
        let shift = hasOrientation ? 12 : 0
        let start = 304 + shift
        // iOS 27.3 also emits a complete EXIF directory with no IFD1.
        // Match every byte, including both independent rational densities.
        let compact = end == 212 + shift
        guard end < d.count, compact || end > start + 2 else { return nil }
        let length = end - start - 2
        let orientation = word(d,48)
        let dpi = word(d,14)
        guard dpi > 0, dpi == word(d,16), hasOrientation ? (1...8).contains(orientation) : dpi == 72
        else { return nil }

        var saved = Directory()
        saved.short(hasOrientation ? 6 : 5)
        if hasOrientation { saved.tag(0x0112,3,orientation) }
        saved.resolution(74 + shift, (compact ? 82 : 74) + shift)
        saved.tag(0x0213,3,1) // centered YCbCr
        saved.tag(0x8769,4,90 + shift)
        saved.long(compact ? 0 : 180 + shift)
        for _ in 0..<2 {
            saved.long(compact ? dpi : 0)
            saved.long(compact ? 1 : 0)
        }
        saved.short(7)
        saved.tag(0x9000,7,0x30323231) // Exif 0221
        saved.tag(0x9101,7,0x01020300)
        saved.tag(0xa000,7,0x30313030) // Flashpix 0100
        saved.tag(0xa001,3,1) // sRGB
        saved.dimensions(size)
        saved.tag(0xa406,3,0)
        saved.long(0)
        if compact {
            saved.short(0) // Exactly two trailing EXIF padding bytes.
            guard d[24..<end].elementsEqual(saved.bytes) else { return nil }
        } else {
            saved.short(6)
            saved.tag(0x0103,3,6)
            saved.resolution(258 + shift,266 + shift)
            saved.tag(0x0201,4,274 + shift)
            saved.tag(0x0202,4,length)
            saved.long(0)
            for _ in 0..<2 { saved.long(72); saved.long(1) }
            guard d[24..<start].elementsEqual(saved.bytes), word(d,end-2) == 0 else { return nil }
            let thumbnail = Data(d[start..<(end-2)])
            guard let small = frame(thumbnail, thumbnail: true),
                  max(small.width,small.height) == 160,
                  abs(small.width * size.height - small.height * size.width) <= max(size.width,size.height),
                  decoded(thumbnail,small) != nil else { return nil }
        }

        var input = Directory()
        input.short(hasOrientation ? 5 : 1)
        if hasOrientation {
            input.tag(0x0112,3,orientation)
            input.resolution(74,82)
        }
        input.tag(0x8769,4,hasOrientation ? 90 : 26)
        input.long(0)
        if hasOrientation {
            for _ in 0..<2 { input.long(dpi); input.long(1) }
        }
        input.short(hasOrientation ? 3 : 2)
        if hasOrientation { input.tag(0xa001,3,1) }
        input.dimensions(size)
        input.long(0)
        var rebuilt = Data(d.prefix(22))
        rebuilt.append(contentsOf: [0,UInt8(input.bytes.count + 2)])
        rebuilt.append(input.bytes)
        rebuilt.append(d[end...])
        return rebuilt
    }
}

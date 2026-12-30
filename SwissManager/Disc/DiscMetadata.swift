import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Everything we learn about a disc by reading its header, FST and banner.
struct DiscMetadata: Codable, Hashable, Sendable {
    var gameID: String          // e.g. "GALE01"
    var discNumber: Int         // 0-based
    var version: Int
    var internalName: String    // Name from the disc header
    var title: String?          // Long title from opening.bnr
    var shortTitle: String?
    var maker: String?
    var gameDescription: String?
    var format: DiscFormat
    var isNKit: Bool
    var discSize: UInt64        // logical size
    var hasAudioStreaming: Bool
    var isDiagnosticDisc: Bool  // ArtX/diagnostic discs cannot boot as NKit
    /// Bytes an NKit copy keeps (system area, FST and files); nil if the FST couldn't be read.
    var dataSize: UInt64? = nil

    /// A full-length disc that isn't NKit yet and can be stored as NKit.
    var canStoreAsNKit: Bool {
        !isNKit && !isDiagnosticDisc && discSize == NKit.fullSize && format != .tgc && format != .nkit
    }

    /// Roughly how large an NKit copy would be.
    var nkitSizeEstimate: UInt64? {
        guard canStoreAsNKit, let d = dataSize else { return nil }
        return min(d, discSize)
    }

    /// A bootable full-size ISO that NKit would shrink by at least 5%.
    var shrinksAsNKit: Bool {
        guard format == .iso, let est = nkitSizeEstimate else { return false }
        return discSize - est >= discSize / 20
    }

    var displayTitle: String {
        let t = (title?.isEmpty == false ? title! : internalName)
        return t.replacingOccurrences(of: "\n", with: " ")
    }

    /// The 4-character ID Swiss uses for per-game settings files.
    var configID: String { String(gameID.prefix(4)) }

    var region: String {
        guard gameID.count >= 4 else { return "?" }
        switch gameID[gameID.index(gameID.startIndex, offsetBy: 3)] {
        case "E": return "NTSC-U"
        case "J": return "NTSC-J"
        case "K": return "NTSC-K"
        case "P", "D", "F", "S", "I", "U", "X", "Y": return "PAL"
        default: return "?"
        }
    }

    /// Whether Swiss will refuse to boot this image as-is.
    var swissPlayabilityWarning: String? {
        if !format.isSwissBootable {
            return "\(format.displayName) images must be converted before Swiss can boot them."
        }
        if isNKit && isDiagnosticDisc {
            return "This disc is not playable in NKit format. Convert it back to a full ISO with NKit."
        }
        return nil
    }
}

enum DiscReader {
    struct Result {
        var metadata: DiscMetadata
        var bannerPNG: Data?
    }

    /// Reads header, FST and banner from any supported container.
    static func read(url: URL) throws -> Result {
        let source = try DiscOpener.open(url)
        return try read(source: source)
    }

    static func read(source: DiscSource) throws -> Result {
        let header = try source.read(at: 0, count: 0x440)
        guard header.count >= 0x440, header.be32(0x1C) == DiscOpener.gcDiscMagic else {
            throw DiscError.notAGameCubeDisc
        }
        let gameID = header.cString(at: 0, maxLength: 6, encoding: .ascii)
        let isJapanese = gameID.count >= 4 && gameID[gameID.index(gameID.startIndex, offsetBy: 3)] == "J"
        let encoding: String.Encoding = isJapanese ? .shiftJIS : .windowsCP1252
        let name = header.cString(at: 0x20, maxLength: 0x3E0, encoding: encoding)
        let isNKit = header.subdata(in: 0x200..<0x208) == Data("NKIT v01".utf8)
        let streaming = header[header.startIndex + 8] != 0
        let consoleID = header[header.startIndex]
        let isDiag = (0x30...0x39).contains(consoleID) && header[header.startIndex + 4] == 0x30 && header[header.startIndex + 5] == 0x31

        var meta = DiscMetadata(gameID: gameID, discNumber: Int(header[header.startIndex + 6]),
                                version: Int(header[header.startIndex + 7]), internalName: name,
                                title: nil, shortTitle: nil, maker: nil, gameDescription: nil,
                                format: source.format, isNKit: isNKit, discSize: source.discSize,
                                hasAudioStreaming: streaming, isDiagnosticDisc: isDiag)
        var png: Data?
        if let bnr = try? readBanner(source: source, header: header) {
            png = bnr.png
            meta.title = bnr.longTitle ?? bnr.shortTitle
            meta.shortTitle = bnr.shortTitle
            meta.maker = bnr.longMaker ?? bnr.shortMaker
            meta.gameDescription = bnr.description
        }
        if let lt = meta.title, lt.isEmpty { meta.title = nil }
        if source.format != .tgc {
            let fstOffset = UInt64(header.be32(0x424)), fstSize = Int(header.be32(0x428))
            if fstSize > 12, fstSize < 16 << 20, fstOffset + UInt64(fstSize) <= source.discSize,
               let fst = try? source.read(at: fstOffset, count: fstSize), fst.count == fstSize {
                meta.dataSize = NKit.dataSize(header: header, fst: fst)
            }
        }
        return Result(metadata: meta, bannerPNG: png)
    }

    struct Banner {
        var png: Data?
        var shortTitle, shortMaker, longTitle, longMaker, description: String?
    }

    /// Locates /opening.bnr through the FST and decodes it.
    static func readBanner(source: DiscSource, header: Data) throws -> Banner? {
        var fstOffset = UInt64(header.be32(0x424))
        let fstSize = Int(header.be32(0x428))
        var fileShift: Int64 = 0
        if source.format == .tgc, let raw = source as? RawDiscSource {
            // TGC stores the FST at a real offset in its own header, and file offsets are virtual.
            let tgc = try raw.file.read(at: 0, count: 0x38)
            let hdr = UInt64(tgc.be32(0x08))
            fstOffset = UInt64(tgc.be32(0x10)) - hdr
            fileShift = Int64(tgc.be32(0x24)) - Int64(tgc.be32(0x34))
        }
        guard fstSize > 12, fstSize < 16 << 20 else { return nil }
        let fst = try source.read(at: fstOffset, count: fstSize)
        guard fst.count == fstSize else { return nil }
        let count = Int(fst.be32(8))
        guard count > 1, count * 12 <= fst.count else { return nil }
        let stringTable = count * 12
        for i in 1..<count {
            let e = i * 12
            let isDir = fst[fst.startIndex + e] != 0
            if isDir { continue }
            let nameOffset = Int(fst.be32(e) & 0x00FF_FFFF)
            let name = fst.cString(at: stringTable + nameOffset, maxLength: 64, encoding: .ascii)
            guard name.lowercased() == "opening.bnr" else { continue }
            let offset = Int64(fst.be32(e + 4)) + fileShift
            let size = Int(fst.be32(e + 8))
            guard size >= 0x1820 + 0x140, offset >= 0 else { return nil }
            let bnr = try source.read(at: UInt64(offset), count: min(size, 0x1960))
            return decodeBanner(bnr, japanese: header.cString(at: 0, maxLength: 6, encoding: .ascii).dropFirst(3).first == "J")
        }
        return nil
    }

    static func decodeBanner(_ bnr: Data, japanese: Bool) -> Banner? {
        guard bnr.count >= 0x1820 + 0x140 else { return nil }
        let magic = String(decoding: bnr.prefix(4), as: UTF8.self)
        guard magic == "BNR1" || magic == "BNR2" else { return nil }
        let encoding: String.Encoding = japanese ? .shiftJIS : .windowsCP1252
        let m = 0x1820
        func field(_ off: Int, _ len: Int) -> String? {
            let s = bnr.cString(at: m + off, maxLength: len, encoding: encoding)
            return s.isEmpty ? nil : s
        }
        let image = bnr.subdata(in: (bnr.startIndex + 0x20)..<(bnr.startIndex + 0x20 + 0x1800))
        return Banner(png: BannerImage.png(fromRGB5A3: image, width: 96, height: 32),
                      shortTitle: field(0, 0x20), shortMaker: field(0x20, 0x20),
                      longTitle: field(0x40, 0x40), longMaker: field(0x80, 0x40),
                      description: field(0xC0, 0x80))
    }
}

enum BannerImage {
    /// Decodes a 4×4-tiled RGB5A3 texture to RGBA8 pixels.
    static func rgba(fromRGB5A3 data: Data, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var src = data.startIndex
        for ty in stride(from: 0, to: height, by: 4) {
            for tx in stride(from: 0, to: width, by: 4) {
                for y in 0..<4 {
                    for x in 0..<4 {
                        guard src + 1 < data.endIndex else { return pixels }
                        let v = UInt16(data[src]) << 8 | UInt16(data[src + 1])
                        src += 2
                        let r, g, b, a: UInt8
                        if v & 0x8000 != 0 {
                            r = UInt8(((v >> 10) & 0x1F) << 3 | ((v >> 10) & 0x1F) >> 2)
                            g = UInt8(((v >> 5) & 0x1F) << 3 | ((v >> 5) & 0x1F) >> 2)
                            b = UInt8((v & 0x1F) << 3 | (v & 0x1F) >> 2)
                            a = 255
                        } else {
                            let a3 = UInt8((v >> 12) & 0x7)
                            a = a3 << 5 | a3 << 2 | a3 >> 1
                            r = UInt8((v >> 8) & 0xF) * 0x11
                            g = UInt8((v >> 4) & 0xF) * 0x11
                            b = UInt8(v & 0xF) * 0x11
                        }
                        let px = tx + x, py = ty + y
                        guard px < width, py < height else { continue }
                        let i = (py * width + px) * 4
                        pixels[i] = r; pixels[i + 1] = g; pixels[i + 2] = b; pixels[i + 3] = a
                    }
                }
            }
        }
        return pixels
    }

    static func png(fromRGB5A3 data: Data, width: Int, height: Int) -> Data? {
        let pixels = rgba(fromRGB5A3: data, width: width, height: height)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }
}

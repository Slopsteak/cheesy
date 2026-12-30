import Foundation

/// Errors raised while reading or converting disc images.
enum DiscError: LocalizedError {
    case unreadable(String)
    case notAGameCubeDisc
    case unsupportedFormat(String)
    case corrupt(String)
    /// The image we just wrote failed its check; the source disc is not at fault.
    case badConversion(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .unreadable(let s): return "Could not read the file: \(s)"
        case .notAGameCubeDisc: return "The file is not a GameCube disc image."
        case .unsupportedFormat(let s): return "Unsupported disc format: \(s)"
        case .corrupt(let s): return "The disc image is damaged: \(s)"
        case .badConversion(let s): return "The converted copy failed its check, so it was not kept. Your original file is unchanged. (\(s))"
        case .cancelled: return "The operation was cancelled."
        }
    }
}

/// Container formats a GameCube disc image may be stored in.
enum DiscFormat: String, Codable, CaseIterable, Sendable {
    case iso        // Plain 1:1 GCM/ISO
    case nkit       // NKit-shrunk ISO (playable by Swiss in most cases)
    case tgc        // Embedded "TGC" demo image
    case ciso       // Compact ISO (block map)
    case gcz        // Dolphin GCZ (zlib blocks)
    case rvz        // Dolphin RVZ (zstd + junk packing)
    case wia        // Wii ISO Archive
    case unknown

    var displayName: String {
        switch self {
        case .iso: return "ISO"
        case .nkit: return "NKit ISO"
        case .tgc: return "TGC"
        case .ciso: return "CISO"
        case .gcz: return "GCZ"
        case .rvz: return "RVZ"
        case .wia: return "WIA"
        case .unknown: return "Unknown"
        }
    }

    /// Formats Swiss can boot directly from an SD card.
    var isSwissBootable: Bool {
        switch self {
        case .iso, .nkit, .tgc: return true
        default: return false
        }
    }

    /// Formats this app can convert to a plain ISO on its own.
    var isConvertible: Bool {
        switch self {
        case .ciso, .gcz, .rvz: return true
        case .wia: return true // only uncompressed/zstd WIA; checked when opened
        default: return false
        }
    }

    static let fileExtensions: Set<String> = ["iso", "gcm", "tgc", "ciso", "cso", "gcz", "rvz", "wia"]
}

/// Random-access view of the *uncompressed* disc data, whatever the container.
protocol DiscSource: AnyObject {
    var format: DiscFormat { get }
    /// Size of the logical (uncompressed) disc in bytes.
    var discSize: UInt64 { get }
    func read(at offset: UInt64, count: Int) throws -> Data
}

/// Thin wrapper over a POSIX file descriptor with positional reads.
final class RandomAccessFile {
    let url: URL
    let fd: Int32
    let size: UInt64

    init(url: URL) throws {
        self.url = url
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw DiscError.unreadable(String(cString: strerror(errno))) }
        var st = stat()
        fstat(fd, &st)
        self.fd = fd
        self.size = UInt64(st.st_size)
    }

    deinit { close(fd) }

    func read(at offset: UInt64, count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        var data = Data(count: count)
        var done = 0
        try data.withUnsafeMutableBytes { (buf: UnsafeMutableRawBufferPointer) in
            while done < count {
                let n = pread(fd, buf.baseAddress! + done, count - done, off_t(offset) + off_t(done))
                if n < 0 {
                    if errno == EINTR { continue }
                    throw DiscError.unreadable(String(cString: strerror(errno)))
                }
                if n == 0 { break }
                done += n
            }
        }
        if done < count { data.count = done }
        return data
    }
}

/// Plain ISO / GCM / NKit / TGC: the file *is* the disc data (TGC with an offset).
final class RawDiscSource: DiscSource {
    let file: RandomAccessFile
    let format: DiscFormat
    let baseOffset: UInt64
    var discSize: UInt64 { file.size - baseOffset }

    init(file: RandomAccessFile, format: DiscFormat, baseOffset: UInt64 = 0) {
        self.file = file
        self.format = format
        self.baseOffset = baseOffset
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        try file.read(at: baseOffset + offset, count: count)
    }
}

enum DiscOpener {
    static let gcDiscMagic: UInt32 = 0xC2339F3D
    static let wiiDiscMagic: UInt32 = 0x5D1C9EA3
    /// Size of a full-length GameCube disc.
    static let gameCubeDiscSize: UInt64 = 1_459_978_240

    /// Sniffs the container format from the first bytes of a file.
    static func detectFormat(file: RandomAccessFile) throws -> DiscFormat {
        let head = try file.read(at: 0, count: 0x440)
        guard head.count >= 0x20 else { return .unknown }
        let magic = head.be32(0)
        if head.prefix(4) == Data("CISO".utf8) { return .ciso }
        if head.le32(0) == 0xB10BC001 { return .gcz }
        if head.prefix(4) == Data([0x52, 0x56, 0x5A, 0x01]) { return .rvz }
        if head.prefix(4) == Data([0x57, 0x49, 0x41, 0x01]) { return .wia }
        if magic == 0xAE0F38A2 { return .tgc }
        if head.count >= 0x208, head.be32(0x1C) == gcDiscMagic {
            if head.subdata(in: 0x200..<0x208) == Data("NKIT v01".utf8) { return .nkit }
            return .iso
        }
        return .unknown
    }

    static func open(_ url: URL) throws -> DiscSource {
        let file = try RandomAccessFile(url: url)
        switch try detectFormat(file: file) {
        case .iso: return RawDiscSource(file: file, format: .iso)
        case .nkit: return RawDiscSource(file: file, format: .nkit)
        case .tgc:
            let hdr = try file.read(at: 0, count: 0x38)
            return RawDiscSource(file: file, format: .tgc, baseOffset: UInt64(hdr.be32(0x08)))
        case .ciso: return try CISODiscSource(file: file)
        case .gcz: return try GCZDiscSource(file: file)
        case .rvz, .wia: return try WIADiscSource(file: file)
        case .unknown: throw DiscError.notAGameCubeDisc
        }
    }
}

// MARK: - Byte helpers

extension Data {
    @inline(__always) func be16(_ o: Int) -> UInt16 {
        let s = startIndex + o
        return UInt16(self[s]) << 8 | UInt16(self[s + 1])
    }
    @inline(__always) func be32(_ o: Int) -> UInt32 {
        let s = startIndex + o
        return UInt32(self[s]) << 24 | UInt32(self[s + 1]) << 16 | UInt32(self[s + 2]) << 8 | UInt32(self[s + 3])
    }
    @inline(__always) func be64(_ o: Int) -> UInt64 { UInt64(be32(o)) << 32 | UInt64(be32(o + 4)) }
    @inline(__always) func le32(_ o: Int) -> UInt32 {
        let s = startIndex + o
        return UInt32(self[s]) | UInt32(self[s + 1]) << 8 | UInt32(self[s + 2]) << 16 | UInt32(self[s + 3]) << 24
    }
    @inline(__always) func le64(_ o: Int) -> UInt64 { UInt64(le32(o)) | UInt64(le32(o + 4)) << 32 }

    /// Reads a NUL-terminated string from a fixed-size field.
    func cString(at o: Int, maxLength: Int, encoding: String.Encoding = .windowsCP1252) -> String {
        let s = startIndex + o
        let end = Swift.min(s + maxLength, endIndex)
        guard s < end else { return "" }
        var e = s
        while e < end && self[e] != 0 { e += 1 }
        let bytes = self[s..<e]
        return (String(data: bytes, encoding: encoding) ?? String(decoding: bytes, as: UTF8.self))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

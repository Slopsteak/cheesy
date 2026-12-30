import Foundation

/// Converts discs into images Swiss can boot: NKit (smaller, the default) or a plain ISO.
enum DiscConverter {
    static let preferNKitKey = "convertToNKit"

    /// Whether conversions produce NKit images (Settings › Converting). On by default.
    static var prefersNKit: Bool {
        UserDefaults.standard.object(forKey: preferNKitKey) as? Bool ?? true
    }

    /// Converts `source` to `destination`. A destination ending in ".nkit.iso" gets an NKit
    /// image (unless the disc already is NKit, then it is just unpacked); anything else gets a
    /// 1:1 ISO. Output goes to a temporary sibling and is moved into place only once checked,
    /// so the original is never touched and a failed run leaves nothing behind.
    static func convert(source url: URL, destination: URL,
                        progress: @escaping (Double) -> Void,
                        isCancelled: @escaping () -> Bool) throws {
        let source = try DiscOpener.open(url)
        let header = try source.read(at: 0, count: 0x440)
        let toNKit = destination.lastPathComponent.lowercased().hasSuffix(".nkit.iso")
            && source.format != .tgc && NKit.canConvert(header: header, discSize: source.discSize)
        guard toNKit || source.format.isConvertible else {
            throw DiscError.unsupportedFormat("\(source.format.displayName) does not need conversion")
        }
        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).partial")
        try? fm.removeItem(at: temp)
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { throw DiscError.unreadable(String(cString: strerror(errno))) }
        var ok = false
        defer {
            close(fd)
            if !ok { try? fm.removeItem(at: temp) }
        }
        if toNKit {
            let result = try NKitWriter.write(source: source, to: fd, progress: { progress($0 * 0.6) },
                                              isCancelled: isCancelled)
            guard fsync(fd) == 0 else { throw DiscError.unreadable("fsync failed") }
            // Rebuild the original from the new image and compare CRCs: only a lossless,
            // correctly laid out image is kept.
            try checkingCopy {
                let check = try DiscOpener.open(temp)
                guard check.format == .nkit else { throw DiscError.badConversion("Converted image is invalid") }
                let verified = try NKitRestorer.verify(nkit: check, isCancelled: isCancelled,
                                                       progress: { progress(0.6 + $0 * 0.4) })
                guard verified.crc == result.originalCRC, verified.storedCRC == result.originalCRC else {
                    throw DiscError.badConversion("It does not rebuild the original disc exactly")
                }
            }
        } else {
            try copyAsISO(source, to: fd, progress: progress, isCancelled: isCancelled)
            guard fsync(fd) == 0 else { throw DiscError.unreadable("fsync failed") }
            try checkingCopy {
                let check = try RandomAccessFile(url: temp)
                guard try DiscOpener.detectFormat(file: check) != .unknown else { throw DiscError.badConversion("Converted image is invalid") }
            }
        }
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        try fm.moveItem(at: temp, to: destination)
        ok = true
    }

    /// Runs a check on a freshly written image. Damage found here is in the new copy, so it
    /// must not be reported as damage to the user's original.
    static func checkingCopy(_ check: () throws -> Void) throws {
        do {
            try check()
        } catch DiscError.corrupt(let detail) {
            throw DiscError.badConversion(detail)
        } catch DiscError.notAGameCubeDisc {
            throw DiscError.badConversion("Converted image is invalid")
        }
    }

    private static func copyAsISO(_ source: DiscSource, to fd: Int32,
                                  progress: @escaping (Double) -> Void,
                                  isCancelled: @escaping () -> Bool) throws {
        let total = source.discSize
        let chunk = 4 << 20
        var offset: UInt64 = 0
        while offset < total {
            if isCancelled() { throw DiscError.cancelled }
            let n = Int(min(UInt64(chunk), total - offset))
            let data = try source.read(at: offset, count: n)
            try data.withUnsafeBytes { buf in
                var written = 0
                while written < buf.count {
                    let w = write(fd, buf.baseAddress! + written, buf.count - written)
                    if w < 0 {
                        if errno == EINTR { continue }
                        throw DiscError.unreadable(String(cString: strerror(errno)))
                    }
                    written += w
                }
            }
            offset += UInt64(n)
            progress(Double(offset) / Double(total))
        }
    }

    /// Name for a converted image: "Game.rvz" → "Game.iso", or "Game.nkit.iso" when the
    /// result is NKit (also when the image inside is already NKit, e.g. NKit in a GCZ).
    static func isoName(for url: URL, isNKit: Bool = false) -> String {
        var base = url.deletingPathExtension().lastPathComponent
        if base.lowercased().hasSuffix(".nkit") { base = String(base.dropLast(5)) }
        return base + (isNKit ? ".nkit.iso" : ".iso")
    }
}

extension DiscMetadata {
    /// Whether converting this disc (with the current setting) produces an NKit image.
    var convertsToNKit: Bool { isNKit || (DiscConverter.prefersNKit && canStoreAsNKit) }

    /// Expected size of the converted image.
    var convertedSizeEstimate: UInt64 {
        DiscConverter.prefersNKit ? (nkitSizeEstimate ?? discSize) : discSize
    }
}

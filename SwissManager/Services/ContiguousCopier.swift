import Foundation
import CryptoKit

/// Copies files to FAT/exFAT cards in a way that keeps them in one contiguous run.
///
/// Finder copies several files at once and interleaves their clusters, which is
/// the main source of fragmentation on Swiss cards. This copier writes one file
/// at a time, reserves the full size up front (F_PREALLOCATE with
/// F_ALLOCATECONTIG), never writes AppleDouble "._" companions, and only gives
/// the file its real name once every byte is on the card.
enum ContiguousCopier {
    struct CopyError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    static let chunkSize = 8 << 20

    /// The name of the disk that holds `url` ("GAMECUBE", "Macintosh HD"), for error messages.
    /// Copies go to cards, libraries and backups, so messages can't assume a card.
    static func volumeName(of url: URL) -> String {
        let folder = url.deletingLastPathComponent()
        return (try? folder.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? "The destination disk"
    }

    static func copy(from source: URL, to destination: URL,
                     progress: ((Int64) -> Void)? = nil,
                     isCancelled: @escaping () -> Bool = { false }) throws {
        let fm = FileManager.default
        try createDirectories(destination.deletingLastPathComponent())
        let temp = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).partial")
        unlink(temp.path)

        let inFD = open(source.path, O_RDONLY)
        guard inFD >= 0 else { throw CopyError(message: "Cannot open \(source.lastPathComponent): \(String(cString: strerror(errno)))") }
        defer { close(inFD) }
        var st = stat()
        fstat(inFD, &st)
        let size = Int64(st.st_size)
        _ = fcntl(inFD, F_RDAHEAD, 1)

        // On a card with gaps, reserve them first so this file lands in one free run
        // (the FAT driver ignores F_ALLOCATECONTIG). Released once the data is on the card.
        let filler = FreeSpaceProbe.active(for: destination)?.reserveGaps(before: size, in: destination.deletingLastPathComponent())
        defer { FreeSpaceProbe.releaseFiller(filler) }

        let outFD = open(temp.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard outFD >= 0 else { throw CopyError(message: "Cannot create file on destination: \(String(cString: strerror(errno)))") }
        var success = false
        defer {
            close(outFD)
            if !success { unlink(temp.path) }
        }
        _ = fcntl(outFD, F_NOCACHE, 1)
        if size > 0 {
            var store = fstore_t(fst_flags: UInt32(F_ALLOCATECONTIG | F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE,
                                 fst_offset: 0, fst_length: off_t(size), fst_bytesalloc: 0)
            if fcntl(outFD, F_PREALLOCATE, &store) == -1 {
                // Not enough contiguous space: fall back to any allocation, still sequential.
                store.fst_flags = UInt32(F_ALLOCATEALL)
                if fcntl(outFD, F_PREALLOCATE, &store) == -1 && errno == ENOSPC {
                    throw CopyError(message: "Not enough free space for \(source.lastPathComponent).")
                }
            }
        }

        let buffer = UnsafeMutableRawPointer.allocate(byteCount: chunkSize, alignment: 4096)
        defer { buffer.deallocate() }
        var copied: Int64 = 0
        while copied < size {
            if isCancelled() { throw CopyError(message: "Cancelled") }
            let want = Int(min(Int64(chunkSize), size - copied))
            let r = pread(inFD, buffer, want, off_t(copied))
            if r < 0 { if errno == EINTR { continue }; throw CopyError(message: "Read failed: \(String(cString: strerror(errno)))") }
            if r == 0 { break }
            var written = 0
            while written < r {
                let w = write(outFD, buffer + written, r - written)
                if w < 0 {
                    let code = errno
                    if code == EINTR { continue }
                    throw CopyError(message: code == ENOSPC ? "\(volumeName(of: destination)) is full." : "Write failed: \(String(cString: strerror(code)))")
                }
                written += w
            }
            copied += Int64(r)
            progress?(copied)
        }
        guard copied == size else { throw CopyError(message: "Source changed while copying.") }
        guard fsync(outFD) == 0 else { throw CopyError(message: "Could not finish writing to \(volumeName(of: destination)).") }
        // Keep the source modification time; it is part of the change-detection key.
        var times = [timespec(tv_sec: st.st_atimespec.tv_sec, tv_nsec: st.st_atimespec.tv_nsec),
                     timespec(tv_sec: st.st_mtimespec.tv_sec, tv_nsec: st.st_mtimespec.tv_nsec)]
        _ = futimens(outFD, &times)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        guard rename(temp.path, destination.path) == 0 else {
            throw CopyError(message: "Could not finalize \(destination.lastPathComponent): \(String(cString: strerror(errno)))")
        }
        success = true
        removeAppleDouble(for: destination)
    }

    /// Creates missing folders, deleting the "._" companion macOS writes for each new folder on FAT.
    static func createDirectories(_ url: URL) throws {
        let fm = FileManager.default
        var missing: [URL] = []
        var cur = url
        while !fm.fileExists(atPath: cur.path) && cur.path != "/" {
            missing.append(cur)
            cur = cur.deletingLastPathComponent()
        }
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        for dir in missing { removeAppleDouble(for: dir) }
    }

    /// Deletes "._name" metadata companions macOS may have left next to a file.
    /// (macOS attaches a com.apple.provenance attribute to every file a process creates,
    /// which FAT can only store as an AppleDouble "._" file.)
    static func removeAppleDouble(for url: URL) {
        let ad = url.deletingLastPathComponent().appendingPathComponent("._" + url.lastPathComponent)
        unlink(ad.path)
    }

    /// Deletes `._*` AppleDouble files and `.DS_Store` files under `root`.
    ///
    /// Uses fts (raw readdir) on purpose: Foundation's directory enumerators hide
    /// `._*` files on volumes without native xattrs, so FileManager never sees them.
    @discardableResult
    static func cleanMacMetadata(in root: URL) -> Int {
        allMacMetadataFiles(in: root).reduce(0) { $0 + (unlink($1) == 0 ? 1 : 0) }
    }

    /// Paths of every `._*` and `.DS_Store` file under `root`, found with raw readdir.
    static func allMacMetadataFiles(in root: URL) -> [String] {
        var found: [String] = []
        root.path.withCString { cpath in
            var paths: [UnsafeMutablePointer<CChar>?] = [strdup(cpath), nil]
            defer { free(paths[0]) }
            guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return }
            defer { fts_close(fts) }
            while let ent = fts_read(fts) {
                let path = String(cString: ent.pointee.fts_path)
                let name = (path as NSString).lastPathComponent
                let info = Int32(ent.pointee.fts_info)
                if info == FTS_D, name == ".Spotlight-V100" || name == ".Trashes" || name == ".fseventsd" {
                    fts_set(fts, ent, FTS_SKIP)
                    continue
                }
                if info == FTS_F || info == FTS_SL || info == FTS_SLNONE || info == FTS_DEFAULT,
                   name.hasPrefix("._") || name == ".DS_Store" {
                    found.append(path)
                }
            }
        }
        return found
    }
}

/// Fast file identity check: size plus SHA-256 over 64 evenly spaced 64 KiB samples.
/// Reads about 4 MiB regardless of file size, so it is practical over SD and SMB.
enum Fingerprint {
    static func quick(_ url: URL) throws -> String {
        let file = try RandomAccessFile(url: url)
        var hasher = SHA256()
        withUnsafeBytes(of: file.size.bigEndian) { hasher.update(bufferPointer: $0) }
        let sample = 64 * 1024
        let samples: UInt64 = 64
        if file.size <= UInt64(sample) * samples {
            hasher.update(data: try file.read(at: 0, count: Int(file.size)))
        } else {
            let span = file.size - UInt64(sample)
            for i in 0..<samples {
                hasher.update(data: try file.read(at: span * i / (samples - 1), count: sample))
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Full SHA-1 of a file, used when the user asks for strict verification.
    static func full(_ url: URL, isCancelled: () -> Bool = { false }) throws -> String {
        let file = try RandomAccessFile(url: url)
        var hasher = Insecure.SHA1()
        var offset: UInt64 = 0
        while offset < file.size {
            if isCancelled() { throw DiscError.cancelled }
            let d = try file.read(at: offset, count: 8 << 20)
            if d.isEmpty { break }
            hasher.update(data: d)
            offset += UInt64(d.count)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

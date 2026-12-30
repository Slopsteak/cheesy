import Foundation

/// Reads a card's free-space map while a job writes to it, so files can be placed contiguously.
///
/// Why this exists: macOS's FAT driver allocates first-fit and silently ignores
/// `F_ALLOCATECONTIG`. On a card with gaps (left by deleted or replaced files), a new
/// game first fills every gap and ends up in dozens of pieces, more than Swiss's
/// 40-fragment limit. Knowing where the gaps are, the copier reserves them with a
/// temporary filler file first, so the game lands in one free run.
///
/// The device is opened once per job (see `RawDevice`): directly for disk images, with
/// one administrator prompt for real card readers. It closes when the job ends.
final class FreeSpaceProbe: @unchecked Sendable {
    let volume: URL
    private let device: RawDevice
    private let lock = NSLock()
    /// Files smaller than this are written without a free-space query.
    fileprivate(set) var minimumProbedSize: Int64 = FreeSpaceProbe.defaultMinimumProbedSize

    private init(volume: URL, device: RawDevice) {
        self.volume = volume
        self.device = device
    }

    // MARK: Registry

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var registry: [String: FreeSpaceProbe] = [:]

    /// The probe registered for the volume that holds `url`, if a job set one up.
    static func active(for url: URL) -> FreeSpaceProbe? {
        guard let mount = mountPoint(of: url) else { return nil }
        return registryLock.withLock { registry[mount] }
    }

    /// Runs `body` with a probe registered for `volume`. If the probe can't start (not FAT,
    /// or the password prompt was cancelled), `body` still runs, just without placement help.
    ///
    /// `required` is for jobs whose whole point is placement (rewriting fragmented files):
    /// the Settings switch is ignored, every file size is placed, and failures are thrown.
    static func with<T>(volume: URL, required: Bool = false, log: (String) -> Void,
                        _ body: () async throws -> T) async throws -> T {
        var probe: FreeSpaceProbe?
        do {
            if required || UserDefaults.standard.object(forKey: "preventFragmentation") as? Bool ?? true {
                probe = try await open(volume: volume)
                if required { probe?.minimumProbedSize = 0 }
            }
        } catch {
            if required { throw error }
            log("Fragmentation prevention is off for this job: \(error.localizedDescription)")
        }
        if required, probe == nil {
            throw SystemTools.Failure(message: "Only FAT and exFAT cards can be rewritten in place.")
        }
        let key = mountPoint(of: volume) ?? volume.path
        if let probe {
            registryLock.withLock { registry[key] = probe }
        }
        defer {
            if probe != nil { registryLock.withLock { registry[key] = nil } }
        }
        return try await body()
    }

    /// Opens a probe for a mounted FAT/exFAT volume.
    static func open(volume: URL) async throws -> FreeSpaceProbe? {
        guard let info = DriveInfo.statfsInfo(volume.path), info.type == "msdos" || info.type == "exfat",
              info.from.hasPrefix("/dev/disk") else { return nil }
        let raw = try await RawDevice.open(HelperCommand.rawPath(of: info.from), access: .read,
                                           reason: "Cheesy wants to read the SD card directly so new games are written in one piece.")
        return FreeSpaceProbe(volume: volume, device: raw)
    }

    /// Current free-space map. Flushes pending writes first so the on-disk FAT is current.
    func report() throws -> FragmentationReport {
        try lock.withLock {
            // Wait until the card has every pending change, deletions included. A stale map
            // shows just-freed clusters as used; the driver would then fill them first.
            if sync_volume_np(volume.path, SYNC_VOLUME_FULLSYNC | SYNC_VOLUME_WAIT) != 0 { sync() }
            return try FATAnalyzer(device: device).analyze(freeSpaceOnly: true)
        }
    }

    // MARK: Filler

    /// By default, files smaller than this aren't worth a free-space query.
    static let defaultMinimumProbedSize: Int64 = 512 * 1024

    /// Reserves the gaps in front of the first free run that can hold `size` bytes, using a
    /// preallocated (never written) filler file in `folder`. Keep the returned descriptor open
    /// until the real file is written, then pass it to `releaseFiller`.
    func reserveGaps(before size: Int64, in folder: URL) -> (fd: Int32, path: String)? {
        guard size >= minimumProbedSize, let report = try? report(),
              let bytes = report.fillerBytes(beforeFileOf: UInt64(size)), bytes > 0 else { return nil }
        let path = folder.appendingPathComponent(".swissmanager-filler").path
        unlink(path)
        let fd = Darwin.open(path, O_RDWR | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else { return nil }
        var store = fstore_t(fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE,
                             fst_offset: 0, fst_length: off_t(bytes), fst_bytesalloc: 0)
        if fcntl(fd, F_PREALLOCATE, &store) == -1 {
            Darwin.close(fd); unlink(path)
            return nil
        }
        return (fd, path)
    }

    static func releaseFiller(_ filler: (fd: Int32, path: String)?) {
        guard let filler else { return }
        Darwin.close(filler.fd)
        unlink(filler.path)
        ContiguousCopier.removeAppleDouble(for: URL(fileURLWithPath: filler.path))
    }

    // MARK: Helpers

    static func mountPoint(of url: URL) -> String? {
        var s = statfs()
        var path = url
        // The file may not exist yet; walk up to an existing folder.
        while statfs(path.path, &s) != 0 {
            let parent = path.deletingLastPathComponent()
            if parent.path == path.path { return nil }
            path = parent
        }
        return withUnsafePointer(to: &s.f_mntonname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
    }
}

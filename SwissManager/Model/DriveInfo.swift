import Foundation
import AppKit

/// A mounted volume that is (or could be) a Swiss SD card.
struct DriveInfo: Identifiable, Hashable, Sendable {
    var url: URL
    var name: String
    var capacity: UInt64
    var available: UInt64
    var fileSystem: String        // "msdos", "exfat", ...
    var allocationBlockSize: Int
    var isRemovable: Bool
    var isManuallyAdded: Bool
    /// What macOS calls the format, e.g. "MS-DOS (FAT32)".
    var formatDescription: String = ""

    var id: String { url.path }
    var used: UInt64 { capacity > available ? capacity - available : 0 }

    var fileSystemLabel: String {
        switch fileSystem {
        case "msdos":
            for t in ["FAT32", "FAT16", "FAT12"] where formatDescription.contains(t) { return t }
            return "FAT"
        case "exfat": return "exFAT"
        default: return fileSystem.uppercased()
        }
    }

    /// Whether Swiss can read this file system at all.
    var isSwissCompatible: Bool { fileSystem == "msdos" || fileSystem == "exfat" }

    static func statfsInfo(_ path: String) -> (type: String, blockSize: Int, from: String)? {
        var s = statfs()
        guard statfs(path, &s) == 0 else { return nil }
        let type = withUnsafeBytes(of: &s.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        let from = withUnsafeBytes(of: &s.f_mntfromname) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
        return (type, Int(s.f_bsize), from)
    }

    static func make(url: URL, manual: Bool = false) -> DriveInfo? {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey,
                                         .volumeLocalizedFormatDescriptionKey]
        guard let v = try? url.resourceValues(forKeys: keys), let fs = statfsInfo(url.path) else { return nil }
        return DriveInfo(url: url, name: v.volumeName ?? url.lastPathComponent,
                         capacity: UInt64(v.volumeTotalCapacity ?? 0), available: UInt64(v.volumeAvailableCapacity ?? 0),
                         fileSystem: fs.type, allocationBlockSize: fs.blockSize,
                         isRemovable: (v.volumeIsRemovable ?? false) || (v.volumeIsEjectable ?? false),
                         isManuallyAdded: manual,
                         formatDescription: v.volumeLocalizedFormatDescription ?? "")
    }

    /// BSD device of the mounted partition, e.g. "disk4s1".
    var bsdName: String? {
        guard let from = Self.statfsInfo(url.path)?.from, from.hasPrefix("/dev/") else { return nil }
        return String(from.dropFirst(5))
    }
}

/// Watches for volumes appearing and disappearing.
@MainActor
final class DriveMonitor {
    private var observers: [NSObjectProtocol] = []
    var onChange: (() -> Void)?

    init() {
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange?() }
            })
        }
    }

    /// Removable/ejectable FAT and exFAT volumes, plus anything that already holds Swiss.
    static func candidateVolumes() -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsInternalKey, .volumeIsLocalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.filter { url in
            guard url.path != "/", let v = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            guard v.volumeIsLocal ?? true else { return false }
            let fs = DriveInfo.statfsInfo(url.path)?.type ?? ""
            let fat = fs == "msdos" || fs == "exfat"
            let external = (v.volumeIsRemovable ?? false) || (v.volumeIsEjectable ?? false) || !(v.volumeIsInternal ?? true)
            guard fat else { return false }
            // Only cards that already hold the loader, or blank cards ready for one. Other
            // external FAT drives (a 3DS card, a camera card) can still be added with ⊕.
            let platform = Platforms.current
            if platform.looksLikeCard(url) { return true }
            return external && isBlank(url)
        }
    }

    /// True when a volume holds nothing but hidden system files, e.g. right after formatting.
    static func isBlank(_ url: URL) -> Bool {
        let ignored: Set<String> = ["System Volume Information"]
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return false }
        return items.allSatisfy { $0.hasPrefix(".") || ignored.contains($0) }
    }
}

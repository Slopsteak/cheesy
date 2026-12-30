import Foundation

/// Keeps macOS from littering Swiss cards with metadata files, and cleans up what it already wrote.
///
/// macOS creates `._*` AppleDouble companions, `.DS_Store`, `.Spotlight-V100`,
/// `.Trashes` and `.fseventsd` on FAT/exFAT volumes. Swiss lists some of these
/// as files, and they add clutter (and fragmentation) between games.
enum MacMetadata {
    struct Result {
        var removed: Int = 0
        var markers: [String] = []
    }

    /// Writes the well-known opt-out markers to the card root:
    /// - `.metadata_never_index`: Spotlight never indexes the volume
    /// - `.Trashes` as an empty *file*: Finder can't create a Trash folder
    /// - `.fseventsd/no_log`: fseventsd stops journaling file events
    /// - `.com.apple.timemachine.donotpresent`: Time Machine never offers the card as a backup disk
    @discardableResult
    static func preventJunk(on volume: URL) -> [String] {
        let fm = FileManager.default
        var written: [String] = []
        func touch(_ rel: String) {
            let url = volume.appendingPathComponent(rel)
            if fm.fileExists(atPath: url.path) { written.append(rel); return }
            if fm.createFile(atPath: url.path, contents: Data()) { written.append(rel) }
        }
        touch(".metadata_never_index")
        touch(".com.apple.timemachine.donotpresent")

        // .Trashes must be a plain file; a directory would let Finder use it.
        let trashes = volume.appendingPathComponent(".Trashes")
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: trashes.path, isDirectory: &isDir), isDir.boolValue {
            try? fm.removeItem(at: trashes)
        }
        touch(".Trashes")

        let fsevents = volume.appendingPathComponent(".fseventsd")
        if fm.fileExists(atPath: fsevents.path, isDirectory: &isDir), !isDir.boolValue { try? fm.removeItem(at: fsevents) }
        try? fm.createDirectory(at: fsevents, withIntermediateDirectories: true)
        // Old event logs are useless on a game card; keep only the no_log marker.
        for item in (try? fm.contentsOfDirectory(atPath: fsevents.path)) ?? [] where item != "no_log" {
            try? fm.removeItem(at: fsevents.appendingPathComponent(item))
        }
        touch(".fseventsd/no_log")
        // Creating the markers themselves makes macOS write "._" companions; remove them.
        for rel in [".metadata_never_index", ".com.apple.timemachine.donotpresent", ".Trashes", ".fseventsd", ".fseventsd/no_log"] {
            ContiguousCopier.removeAppleDouble(for: volume.appendingPathComponent(rel))
        }
        return written
    }

    /// Removes AppleDouble files, .DS_Store files, Spotlight indexes and Trash contents.
    @discardableResult
    static func clean(_ volume: URL) -> Int {
        let fm = FileManager.default
        var removed = ContiguousCopier.cleanMacMetadata(in: volume)
        for rel in [".Spotlight-V100", ".TemporaryItems", ".DocumentRevisions-V100", ".apdisk"] {
            let url = volume.appendingPathComponent(rel)
            if fm.fileExists(atPath: url.path), (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    /// Full treatment: clean existing junk, then put the opt-out markers in place.
    static func cleanAndProtect(_ volume: URL) -> Result {
        // Markers first so Spotlight/fseventsd stop writing before we sweep.
        let markers = preventJunk(on: volume)
        let removed = clean(volume)
        // Spotlight may already have an index registered; ask it to stop (best effort, no prompt).
        let mdutil = Process()
        mdutil.executableURL = URL(fileURLWithPath: "/usr/bin/mdutil")
        mdutil.arguments = ["-i", "off", volume.path]
        mdutil.standardOutput = FileHandle.nullDevice
        mdutil.standardError = FileHandle.nullDevice
        try? mdutil.run()
        mdutil.waitUntilExit()
        return Result(removed: removed, markers: markers)
    }
}

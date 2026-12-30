import Foundation

/// Finds disc images under a folder and resolves their metadata through the cache.
enum GameScanner {
    struct FileRecord: Sendable {
        var url: URL
        var relativePath: String
        var size: UInt64
        var modified: Date
        var cacheKey: String { MetadataCache.key(path: url.path, size: size, modified: modified) }
    }

    /// Root-level files that look like discs but are loaders (GC Loader's boot.iso, Swiss ISOs).
    static func isLoaderFile(_ relativePath: String) -> Bool {
        let lower = relativePath.lowercased()
        return lower == "boot.iso" || (lower.hasPrefix("swiss_r") && !lower.contains("/"))
    }

    static func listFiles(root: URL, skipSystemFolders: Bool, platform: any ConsolePlatform = Platforms.current) -> [FileRecord] {
        let systemFolders = platform.cardSystemFolders
        let extensions = platform.gameFileExtensions
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [FileRecord] = []
        for case let url as URL in e {
            let name = url.lastPathComponent
            if name.hasPrefix("._") { continue }
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if v.isDirectory == true {
                if skipSystemFolders && e.level == 1 && systemFolders.contains(name.lowercased()) { e.skipDescendants() }
                continue
            }
            guard v.isRegularFile == true else { continue }
            let ext = url.pathExtension.lowercased()
            guard extensions.contains(ext) else { continue }
            guard let rel = url.path(relativeTo: root) else { continue }
            if skipSystemFolders && platform.isLoaderFile(rel) { continue }
            let size = UInt64(v.fileSize ?? 0)
            guard size >= 0x440 else { continue }
            out.append(FileRecord(url: url, relativePath: rel, size: size, modified: v.contentModificationDate ?? .distantPast))
        }
        return out.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
    }

    /// Game populated from the cache only (no disc reads). `nil` metadata means "needs reading".
    static func cachedGame(_ r: FileRecord) async -> (Game, Bool) {
        var g = Game(url: r.url, relativePath: r.relativePath, fileSize: r.size, modified: r.modified)
        if let e = await MetadataCache.shared.entry(for: r.cacheKey) {
            g.metadata = e.metadata
            g.bannerFile = MetadataCache.shared.bannerURL(e.bannerName)
            g.error = e.error
            return (g, true)
        }
        return (g, false)
    }

    /// Reads a disc and stores the result in the cache.
    static func readGame(_ r: FileRecord) async -> Game {
        var g = Game(url: r.url, relativePath: r.relativePath, fileSize: r.size, modified: r.modified)
        let result: (DiscMetadata?, Data?, String?) = await Task.detached(priority: .utility) {
            do {
                let res = try Platforms.current.readGame(r.url)
                return (res.metadata, res.artworkPNG, nil)
            } catch {
                return (nil, nil, error.localizedDescription)
            }
        }.value
        let e = await MetadataCache.shared.store(r.cacheKey, metadata: result.0, bannerPNG: result.1, error: result.2)
        g.metadata = e.metadata
        g.bannerFile = MetadataCache.shared.bannerURL(e.bannerName)
        g.error = e.error
        return g
    }

    /// Fingerprint through the cache.
    static func fingerprint(of url: URL) async throws -> String {
        let v = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let key = MetadataCache.key(path: url.path, size: UInt64(v.fileSize ?? 0), modified: v.contentModificationDate ?? .distantPast)
        if let fp = await MetadataCache.shared.fingerprint(for: key) { return fp }
        let fp = try await Task.detached(priority: .utility) { try Fingerprint.quick(url) }.value
        await MetadataCache.shared.setFingerprint(fp, for: key)
        return fp
    }
}

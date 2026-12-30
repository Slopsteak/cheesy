import Foundation
import CryptoKit

/// Persistent cache of disc metadata, banners and fingerprints keyed by
/// path + size + modification time, so listings load instantly after the first scan.
actor MetadataCache {
    static let shared = MetadataCache()

    struct Entry: Codable {
        var metadata: DiscMetadata?
        var bannerName: String?
        var error: String?
        var fingerprint: String?
        var lastSeen: Date
    }

    private var entries: [String: Entry] = [:]
    private var loaded = false
    private var dirty = false
    private var saveTask: Task<Void, Never>?
    /// Bump when the way metadata is computed changes; older caches are discarded.
    /// v2: CISO images report their trimmed size instead of a full disc.
    static let schemaVersion = 3
    private let file = AppPaths.cache.appendingPathComponent("metadata-v\(MetadataCache.schemaVersion).json")

    static func key(path: String, size: UInt64, modified: Date) -> String {
        "\(path)|\(size)|\(Int(modified.timeIntervalSince1970))"
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        // Drop caches written by older schema versions.
        for old in ["metadata.json"] + (1..<Self.schemaVersion).map({ "metadata-v\($0).json" }) {
            try? FileManager.default.removeItem(at: AppPaths.cache.appendingPathComponent(old))
        }
        if let data = try? Data(contentsOf: file),
           let decoded = try? JSONDecoder.iso.decode([String: Entry].self, from: data) {
            entries = decoded
        }
    }

    func entry(for key: String) -> Entry? {
        load()
        guard var e = entries[key] else { return nil }
        e.lastSeen = Date()
        entries[key] = e
        return e
    }

    func store(_ key: String, metadata: DiscMetadata?, bannerPNG: Data?, error: String?) -> Entry {
        load()
        var bannerName: String?
        if let png = bannerPNG {
            let name = SHA256.hash(data: png).prefix(16).map { String(format: "%02x", $0) }.joined() + ".png"
            let url = AppPaths.banners.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) { try? png.write(to: url) }
            bannerName = name
        }
        let e = Entry(metadata: metadata, bannerName: bannerName, error: error,
                      fingerprint: entries[key]?.fingerprint, lastSeen: Date())
        entries[key] = e
        scheduleSave()
        return e
    }

    func setFingerprint(_ fp: String, for key: String) {
        load()
        guard var e = entries[key] else {
            entries[key] = Entry(metadata: nil, bannerName: nil, error: nil, fingerprint: fp, lastSeen: Date())
            scheduleSave()
            return
        }
        e.fingerprint = fp
        entries[key] = e
        scheduleSave()
    }

    func fingerprint(for key: String) -> String? {
        load()
        return entries[key]?.fingerprint
    }

    nonisolated func bannerURL(_ name: String?) -> URL? {
        name.map { AppPaths.banners.appendingPathComponent($0) }
    }

    func clear() {
        entries = [:]
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: AppPaths.banners)
        _ = AppPaths.banners
    }

    var count: Int { load(); return entries.count }

    private func scheduleSave() {
        dirty = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            await self?.save()
        }
    }

    func save() {
        guard dirty else { return }
        dirty = false
        // Drop entries not seen for 90 days.
        let cutoff = Date().addingTimeInterval(-90 * 86400)
        entries = entries.filter { $0.value.lastSeen > cutoff }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(entries) { try? data.write(to: file, options: .atomic) }
    }
}

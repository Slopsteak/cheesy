import Foundation

/// A published Swiss build on GitHub.
struct SwissRelease: Codable, Hashable, Sendable {
    var tag: String            // "v0.7.0"
    var name: String           // "Swiss v0.7.0"
    var revision: Int          // 2174
    var commit: String?        // full SHA of the tagged commit
    var publishedAt: Date
    var archiveURL: URL        // swiss_rNNNN.tar.xz
    var htmlURL: URL?

    var versionLabel: String {
        let v = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return v.contains("r\(revision)") ? v : "\(v) (r\(revision))"
    }
}

/// How Swiss is launched from the card. Determines which release files are installed.
enum SwissBootMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case picoBoot, picoLoader, flippyDrive, gcLoader, wii, dol, actionReplay

    var id: String { rawValue }

    /// PicoBoot and PicoLoader boot the same files from the card and differ only in firmware.
    var usesPicoFirmware: Bool { self == .picoBoot || self == .picoLoader }

    var title: String {
        switch self {
        case .picoBoot: return "PicoBoot (gekkoboot)"
        case .picoLoader: return "PicoLoader (gekkoboot)"
        case .flippyDrive: return "FlippyDrive"
        case .gcLoader: return "GC Loader"
        case .wii: return "Wii Homebrew Channel"
        case .dol: return "SD2SP2 / Memory Card Exploit"
        case .actionReplay: return "Action Replay"
        }
    }

    var detail: String {
        switch self {
        case .picoBoot, .picoLoader: return "Installs ipl.dol and the apploader patch. Updates a .uf2 firmware file if one is on the card."
        case .flippyDrive: return "Installs boot.dol to the card root."
        case .gcLoader: return "Installs boot.iso to the card root."
        case .wii: return "Installs apps/swiss-gc for the Homebrew Channel."
        case .dol: return "Installs swiss_rXXXX.dol to the card root for exploit or IPL loaders."
        case .actionReplay: return "Installs AUTOEXEC.DOL and swiss_rXXXX.dol for the SD Media Launcher."
        }
    }
}

/// Fetches, caches and unpacks Swiss releases.
actor SwissReleaseService {
    static let shared = SwissReleaseService()
    private let repo = "emukidid/swiss-gc"
    private var cached: (date: Date, releases: [SwissRelease])?

    private var cacheFile: URL { AppPaths.support.appendingPathComponent("swiss-releases.json") }

    func releases(forceRefresh: Bool = false) async throws -> [SwissRelease] {
        if !forceRefresh, let c = cached, Date().timeIntervalSince(c.date) < 3600 { return c.releases }
        if !forceRefresh, let data = try? Data(contentsOf: cacheFile),
           let attrs = try? FileManager.default.attributesOfItem(atPath: cacheFile.path),
           let mod = attrs[.modificationDate] as? Date, Date().timeIntervalSince(mod) < 3600,
           let list = try? JSONDecoder.iso.decode([SwissRelease].self, from: data) {
            cached = (mod, list)
            return list
        }
        let list = try await fetch()
        cached = (Date(), list)
        try? JSONEncoder.iso.encode(list).write(to: cacheFile, options: .atomic)
        return list
    }

    func latest(forceRefresh: Bool = false) async throws -> SwissRelease? {
        try await releases(forceRefresh: forceRefresh).max { $0.revision < $1.revision }
    }

    private struct GHRelease: Decodable {
        struct Asset: Decodable { var name: String; var browser_download_url: URL }
        var tag_name: String
        var name: String?
        var published_at: Date
        var html_url: URL?
        var draft: Bool
        var prerelease: Bool
        var assets: [Asset]
    }
    private struct GHTag: Decodable {
        struct Commit: Decodable { var sha: String }
        var name: String
        var commit: Commit
    }

    private func get<T: Decodable>(_ path: String, as: T.Type) async throws -> T {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/\(path)")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Cheesy", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw SystemTools.Failure(message: "GitHub returned HTTP \(http.statusCode)")
        }
        return try JSONDecoder.iso.decode(T.self, from: data)
    }

    private func fetch() async throws -> [SwissRelease] {
        async let releasesReq = get("releases?per_page=40", as: [GHRelease].self)
        async let tagsReq = get("tags?per_page=100", as: [GHTag].self)
        let gh = try await releasesReq
        let tags = (try? await tagsReq) ?? []
        let tagCommits = Dictionary(tags.map { ($0.name, $0.commit.sha) }, uniquingKeysWith: { a, _ in a })
        return gh.compactMap { r in
            guard !r.draft, !r.prerelease,
                  let asset = r.assets.first(where: { $0.name.hasPrefix("swiss_r") && $0.name.hasSuffix(".tar.xz") }),
                  let rev = Int(asset.name.dropFirst("swiss_r".count).dropLast(".tar.xz".count)) else { return nil }
            return SwissRelease(tag: r.tag_name, name: r.name ?? r.tag_name, revision: rev,
                                commit: tagCommits[r.tag_name], publishedAt: r.published_at,
                                archiveURL: asset.browser_download_url, htmlURL: r.html_url)
        }
    }

    /// Downloads and extracts a release, returning the folder containing its files.
    func prepare(_ release: SwissRelease, progress: (@Sendable (Double) -> Void)? = nil) async throws -> URL {
        let folder = AppPaths.releases.appendingPathComponent("swiss_r\(release.revision)")
        let marker = folder.appendingPathComponent(".complete")
        if FileManager.default.fileExists(atPath: marker.path) { return folder }
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let archive = try await Downloader.download(release.archiveURL, progress: progress)
        defer { try? FileManager.default.removeItem(at: archive) }
        try await SystemTools.run("/usr/bin/tar", ["-xJf", archive.path, "-C", folder.path, "--strip-components", "1"])
        try verifyChecksums(in: folder, revision: release.revision)
        FileManager.default.createFile(atPath: marker.path, contents: Data())
        return folder
    }

    /// Checks files against the swiss_rNNNN.sha256 manifest shipped in every release.
    private func verifyChecksums(in folder: URL, revision: Int) throws {
        let manifest = folder.appendingPathComponent("swiss_r\(revision).sha256")
        guard let text = try? String(contentsOf: manifest, encoding: .utf8) else { return }
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            // Paths look like "./swiss_rNNNN/DOL/swiss_rNNNN.dol"
            var rel = parts[1]
            if rel.hasPrefix("./") { rel = String(rel.dropFirst(2)) }
            if let slash = rel.firstIndex(of: "/") { rel = String(rel[rel.index(after: slash)...]) }
            let url = folder.appendingPathComponent(rel)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let digest = try FileHash.sha256(url)
            if digest != parts[0].lowercased() {
                throw SystemTools.Failure(message: "Checksum mismatch for \(rel). The download may be damaged.")
            }
        }
    }
}

enum Downloader {
    /// Downloads to a temporary file with optional progress.
    static func download(_ url: URL, userAgent: String = "Cheesy", progress: (@Sendable (Double) -> Void)? = nil) async throws -> URL {
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw SystemTools.Failure(message: "Download failed (HTTP \(http.statusCode))")
        }
        let expected = response.expectedContentLength
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "-" + (response.suggestedFilename ?? url.lastPathComponent))
        FileManager.default.createFile(atPath: dest.path, contents: nil)
        let handle = try FileHandle(forWritingTo: dest)
        defer { try? handle.close() }
        var buffer = Data()
        buffer.reserveCapacity(1 << 20)
        var received: Int64 = 0
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count >= 1 << 20 {
                try handle.write(contentsOf: buffer)
                received += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if expected > 0 { progress?(Double(received) / Double(expected)) }
            }
        }
        try handle.write(contentsOf: buffer)
        progress?(1)
        return dest
    }

    /// HEAD request returning the server's suggested file name.
    static func suggestedFilename(_ url: URL, userAgent: String) async throws -> String? {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (_, resp) = try await URLSession.shared.data(for: req)
        return resp.suggestedFilename
    }
}

enum FileHash {
    static func sha256(_ url: URL) throws -> String {
        let file = try RandomAccessFile(url: url)
        var hasher = SHA256Hasher()
        var offset: UInt64 = 0
        while offset < file.size {
            let d = try file.read(at: offset, count: 4 << 20)
            if d.isEmpty { break }
            hasher.update(d)
            offset += UInt64(d.count)
        }
        return hasher.hex
    }
}

import CryptoKit
struct SHA256Hasher {
    private var h = SHA256()
    mutating func update(_ d: Data) { h.update(data: d) }
    var hex: String { h.finalize().map { String(format: "%02x", $0) }.joined() }
}

extension JSONDecoder {
    static var iso: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
extension JSONEncoder {
    static var iso: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }
}

enum AppPaths {
    static let support: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Cheesy", isDirectory: true)
        // The app used to be called Swiss Manager: bring its libraries, cache and backups along.
        let old = base.appendingPathComponent("Swiss Manager", isDirectory: true)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path), fm.fileExists(atPath: old.path) {
            try? fm.moveItem(at: old, to: url)
        }
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    static var cache: URL { sub("Cache") }
    static var banners: URL { sub("Cache/Banners") }
    static var releases: URL { sub("Releases") }
    static var cardBackups: URL { sub("Card Backups") }

    private static func sub(_ name: String) -> URL {
        let url = support.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

import Foundation

/// Game Boy Interface (by Extrems) release and install handling.
struct GBIRelease: Codable, Hashable, Sendable {
    var date: String        // "20261127"
    var fileName: String    // "gbi-20261127.zip"

    var displayDate: String {
        guard date.count == 8 else { return date }
        let y = date.prefix(4), m = date.dropFirst(4).prefix(2), d = date.suffix(2)
        return "\(y)-\(m)-\(d)"
    }
}

struct GBIInstallInfo: Hashable, Sendable {
    var dolFiles: [String]          // root-level gbi*.dol and apps/gbi*/ files
    var hasDataFolder: Bool         // GBI/
    var buildRevision: Int?         // libogc-rice revision embedded in the DOL
    var recordedDate: String?       // version file written by this app

    var isInstalled: Bool { !dolFiles.isEmpty || hasDataFolder }

    var label: String {
        if let d = recordedDate { return "GBI \(GBIRelease(date: d, fileName: "").displayDate)" }
        if let r = buildRevision { return "GBI (build r\(r))" }
        return isInstalled ? "GBI" : "Not installed"
    }
}

enum GBIService {
    static let latestURL = URL(string: "https://files.extremscorner.org/gamecube/apps/gbi/latest")!
    static let userAgent = "Mozilla/5.0 (Macintosh) Cheesy"
    static let versionFile = "GBI/.swissmanager-version"
    static let variants = ["gbi", "gbihf", "gbisr"]

    static func latest() async throws -> GBIRelease? {
        guard let name = try await Downloader.suggestedFilename(latestURL, userAgent: userAgent) else { return nil }
        // "gbi-20261127.zip"
        let digits = name.filter(\.isNumber)
        guard digits.count == 8 else { return nil }
        return GBIRelease(date: digits, fileName: name)
    }

    static func detect(volume: URL) -> GBIInstallInfo {
        let fm = FileManager.default
        let root = (try? fm.contentsOfDirectory(atPath: volume.path)) ?? []
        var dols = root.filter { isGBIDol($0) }
        for v in variants {
            let dir = volume.appendingPathComponent("apps/\(v)")
            if let items = try? fm.contentsOfDirectory(atPath: dir.path) {
                dols += items.filter { $0.hasSuffix(".dol") || $0.hasSuffix(".dol+cli") }.map { "apps/\(v)/\($0)" }
            }
        }
        var rev: Int?
        if let first = dols.first { rev = buildRevision(volume.appendingPathComponent(first)) }
        let recorded = (try? String(contentsOf: volume.appendingPathComponent(versionFile), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var isDir: ObjCBool = false
        let hasData = fm.fileExists(atPath: volume.appendingPathComponent("GBI").path, isDirectory: &isDir) && isDir.boolValue
        return GBIInstallInfo(dolFiles: dols, hasDataFolder: hasData, buildRevision: rev, recordedDate: recorded)
    }

    static func isGBIDol(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard !lower.hasPrefix("._"), lower.hasSuffix(".dol") || lower.hasSuffix(".dol+cli") else { return false }
        return variants.contains { lower.hasPrefix($0 + ".") || lower.hasPrefix($0 + "-") }
    }

    /// GBI builds embed "libogc-rice rNNNN.hash"; the number increases with every build.
    static func buildRevision(_ url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let r = data.range(of: Data("libogc-rice r".utf8)) else { return nil }
        var end = r.upperBound
        while end < data.endIndex && data[end] >= 0x30 && data[end] <= 0x39 { end += 1 }
        return Int(String(decoding: data[r.upperBound..<end], as: UTF8.self))
    }

    /// Downloads and unpacks the latest release.
    static func prepare(_ release: GBIRelease) async throws -> URL {
        let folder = AppPaths.releases.appendingPathComponent("gbi-\(release.date)")
        let marker = folder.appendingPathComponent(".complete")
        if FileManager.default.fileExists(atPath: marker.path) { return folder }
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let zip = try await Downloader.download(latestURL, userAgent: userAgent)
        defer { try? FileManager.default.removeItem(at: zip) }
        try await SystemTools.run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path])
        FileManager.default.createFile(atPath: marker.path, contents: Data())
        return folder
    }

    /// Latest build revision available in an unpacked release.
    static func releaseBuildRevision(_ folder: URL) -> Int? {
        buildRevision(folder.appendingPathComponent("apps/gbi/gbi.dol"))
    }

    /// Updates every GBI file already on the card, or performs a fresh install of
    /// the GBI data folder plus `<variant>.dol` at the root.
    static func install(release: GBIRelease, from folder: URL, to volume: URL, existing: GBIInstallInfo,
                        freshVariant: String = "gbi", includeMemoryCardBackups: Bool = false,
                        log: (String) -> Void) throws {
        let fm = FileManager.default
        var copies: [(URL, URL)] = []

        func addTree(_ rel: String) {
            let src = folder.appendingPathComponent(rel)
            guard let e = fm.enumerator(at: src, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
            for case let f as URL in e where (try? f.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true {
                guard let sub = f.path(relativeTo: folder) else { continue }
                copies.append((f, volume.appendingPathComponent(sub)))
            }
        }

        if existing.isInstalled {
            for rel in existing.dolFiles {
                let name = (rel as NSString).lastPathComponent
                let family = variants.sorted { $0.count > $1.count }.first { name.lowercased().hasPrefix($0) } ?? "gbi"
                let src = folder.appendingPathComponent("apps/\(family)/\(name)")
                if fm.fileExists(atPath: src.path) {
                    copies.append((src, volume.appendingPathComponent(rel)))
                } else {
                    log("No update found for \(rel); left as is")
                }
            }
            addTree("GBI")
            if fm.fileExists(atPath: volume.appendingPathComponent("MCBACKUP").path) { addTree("MCBACKUP") }
        } else {
            addTree("GBI")
            copies.append((folder.appendingPathComponent("apps/\(freshVariant)/\(freshVariant).dol"),
                           volume.appendingPathComponent("\(freshVariant).dol")))
            if includeMemoryCardBackups { addTree("MCBACKUP") }
        }
        for (src, dst) in copies where !src.lastPathComponent.hasPrefix("._") {
            log("Writing \(dst.path(relativeTo: volume) ?? dst.lastPathComponent)")
            try ContiguousCopier.copy(from: src, to: dst)
        }
        try release.date.write(to: volume.appendingPathComponent(versionFile), atomically: false, encoding: .utf8)
        ContiguousCopier.removeAppleDouble(for: volume.appendingPathComponent(versionFile))
    }
}

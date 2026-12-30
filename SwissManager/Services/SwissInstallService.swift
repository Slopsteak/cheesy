import Foundation

/// What we found about Swiss on a card.
struct SwissInstallInfo: Hashable, Sendable {
    struct BootFile: Hashable, Sendable {
        var relativePath: String
        var version: String?     // "0.6", "0.7.0"
        var revision: Int?
        var commit: String?
        var method: SwissBootMethod?
    }
    /// The boot method the card is set up for.
    var method: SwissBootMethod?
    /// Nothing on the card says whether it is for PicoBoot or PicoLoader.
    var methodIsGuess = false
    var bootFiles: [BootFile]
    var firmwareFiles: [String]   // .uf2 files at the root
    var hasSettings: Bool

    var isInstalled: Bool { !bootFiles.isEmpty }
    /// The files that the card's boot method starts. Leftovers from other methods don't count,
    /// because updating never touches them.
    var activeFiles: [BootFile] { bootFiles.filter { $0.method == method } }
    /// The oldest build that boots; that's what needs updating.
    var revision: Int? { activeFiles.compactMap(\.revision).min() }
    var version: String? { activeFiles.first?.version }
    var commit: String? { activeFiles.first?.commit }

    var label: String {
        if let r = revision { return "Swiss r\(r)" }
        if let v = version { return "Swiss \(v)" }
        return isInstalled ? "Swiss (unknown build)" : "Not installed"
    }
}

enum SwissInstallService {
    // MARK: Detection

    /// Records the boot method Cheesy last installed (see `GBIService.versionFile`).
    static let methodFile = "swiss/.swissmanager-boot-method"

    /// Finds the Swiss boot files on a card and the boot method they belong to.
    ///
    /// Several methods can have files on one card (a leftover `swiss_rNNNN.dol` next to
    /// `ipl.dol`, say). The method Cheesy last installed wins while its boot file is still
    /// there; otherwise the method with the newest build does.
    static func detect(volume: URL, releases: [SwissRelease]) -> SwissInstallInfo {
        let fm = FileManager.default
        let rootItems = (try? fm.contentsOfDirectory(atPath: volume.path)) ?? []
        var files: [SwissInstallInfo.BootFile] = []

        func probe(_ rel: String, _ m: SwissBootMethod) {
            let url = volume.appendingPathComponent(rel)
            guard fm.fileExists(atPath: url.path) else { return }
            guard var info = readVersion(url) else { return }
            info.relativePath = rel
            info.method = m
            resolveRevision(&info, releases: releases)
            files.append(info)
        }

        let uf2 = rootItems.filter { $0.lowercased().hasSuffix(".uf2") && !$0.hasPrefix("._") }
        let firmware = firmwareMethod(of: uf2, in: volume)
        let recorded = (try? String(contentsOf: volume.appendingPathComponent(methodFile), encoding: .utf8))
            .flatMap { SwissBootMethod(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        // PicoBoot and PicoLoader boot the same ipl.dol. The firmware file tells them apart, and
        // beats the record because it may have been swapped by hand since.
        let picoMethod = firmware ?? recorded.flatMap { $0.usesPicoFirmware ? $0 : nil }

        probe("ipl.dol", picoMethod ?? .picoBoot)
        probe("boot.dol", .flippyDrive)
        probe("boot.iso", .gcLoader)
        probe("apps/swiss-gc/boot.dol", .wii)
        let hasAutoexec = rootItems.contains { $0.lowercased() == "autoexec.dol" }
        for name in rootItems.sorted() where name.lowercased().hasPrefix("swiss_r") && name.lowercased().hasSuffix(".dol") {
            probe(name, hasAutoexec ? .actionReplay : .dol)
        }

        let wanted = recorded.map { $0.usesPicoFirmware ? picoMethod ?? $0 : $0 }
        var method = wanted.flatMap { w in files.contains { $0.method == w } ? w : nil }
        if method == nil {
            // Files are in order of preference, so only a strictly newer build displaces one.
            var best: SwissInstallInfo.BootFile?
            for f in files where best == nil || (f.revision ?? -1) > (best?.revision ?? -1) { best = f }
            method = best?.method ?? firmware
        }
        return SwissInstallInfo(method: method, methodIsGuess: method == .picoBoot && picoMethod == nil,
                                bootFiles: files, firmwareFiles: uf2,
                                hasSettings: fm.fileExists(atPath: volume.appendingPathComponent("swiss/settings/global.ini").path))
    }

    /// The Pico mod that a card's firmware files are for. Swiss's own files count first (newest
    /// build first), then any others.
    static func firmwareMethod(of uf2: [String], in volume: URL) -> SwissBootMethod? {
        func rank(_ name: String) -> Int {
            let n = name.lowercased()
            return n.hasPrefix("swiss_r") ? Int(n.dropFirst("swiss_r".count).prefix { $0.isNumber }) ?? 0 : -1
        }
        for name in uf2.sorted(by: { (rank($0), $1) > (rank($1), $0) }) {
            if let m = firmwareMethod(volume.appendingPathComponent(name)) { return m }
        }
        return nil
    }

    /// Reads the first UF2 block. Release firmware for both mods is named `swiss_rNNNN.uf2`, but
    /// PicoBoot's holds an "IPLBOOT " executable and PicoLoader's a GameCube disc image.
    static func firmwareMethod(_ url: URL) -> SwissBootMethod? {
        let name = url.lastPathComponent.lowercased()
        let named: SwissBootMethod? = name.contains("picoloader") ? .picoLoader : name.contains("picoboot") ? .picoBoot : nil
        guard let handle = try? FileHandle(forReadingFrom: url) else { return named }
        defer { try? handle.close() }
        guard let block = try? handle.read(upToCount: 512), block.count == 512,
              block.prefix(8) == Data([0x55, 0x46, 0x32, 0x0A, 0x57, 0x51, 0x5D, 0x9E]) else { return named }
        let payload = Data(block[32...])
        if payload.prefix(8) == Data("IPLBOOT ".utf8) { return .picoBoot }
        if payload[0x1C..<0x20] == Data([0xC2, 0x33, 0x9F, 0x3D]) { return .picoLoader }
        return named
    }

    /// Extracts version, commit and revision strings from a Swiss DOL/ISO.
    /// Swiss executables carry an xz-compressed payload; the strings live inside it.
    static func readVersion(_ url: URL) -> SwissInstallInfo.BootFile? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        var payload = data
        let magic = Data([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])
        if let r = data.range(of: magic), let decoded = Inflate.xz(data.subdata(in: r.lowerBound..<data.endIndex)), decoded.count > 1024 {
            payload = decoded
        }
        guard let vr = payload.range(of: Data("Swiss version ".utf8)) else { return nil }
        let version = payload.cString(at: vr.upperBound - payload.startIndex, maxLength: 16, encoding: .ascii)
        var commit: String?
        var revision: Int?
        if let cr = payload.range(of: Data("GIT Commit: %s".utf8)) {
            // Layout: ...\0<hex commit>\0\0..GIT Commit: %s\n\0<revision>\0..GIT Revision: %s
            var i = cr.lowerBound - 1
            while i > payload.startIndex && payload[i] == 0 { i -= 1 }
            var end = i + 1
            while i > payload.startIndex, let c = Optional(payload[i]), (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66) { i -= 1 }
            if end - (i + 1) >= 7 { commit = String(decoding: payload[(i + 1)..<end], as: UTF8.self) }
            // Older builds store the revision as a string right after the commit format.
            var j = cr.upperBound
            while j < payload.endIndex && (payload[j] == 0x0A || payload[j] == 0) { j += 1 }
            end = j
            while end < payload.endIndex && payload[end] >= 0x30 && payload[end] <= 0x39 { end += 1 }
            if end > j, end - j <= 6 { revision = Int(String(decoding: payload[j..<end], as: UTF8.self)) }
        }
        return .init(relativePath: url.lastPathComponent, version: version, revision: revision, commit: commit)
    }

    static func resolveRevision(_ info: inout SwissInstallInfo.BootFile, releases: [SwissRelease]) {
        guard info.revision == nil else { return }
        if let c = info.commit, let r = releases.first(where: { $0.commit?.hasPrefix(c) == true }) {
            info.revision = r.revision
        } else if let v = info.version, let r = releases.first(where: { $0.tag == "v\(v)" }) {
            info.revision = r.revision
        }
    }

    // MARK: Installation

    /// Relative paths of regular files under a staging folder, skipping macOS archive cruft.
    static func stagedFiles(in staging: URL) -> [String] {
        guard let e = FileManager.default.enumerator(at: staging, includingPropertiesForKeys: [.isDirectoryKey]) else { return [] }
        var out: [String] = []
        for case let src as URL in e {
            if (try? src.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            guard let rel = src.path(relativeTo: staging) else { continue }
            if rel.hasPrefix("__MACOSX") || src.lastPathComponent.hasPrefix("._") { continue }
            out.append(rel)
        }
        return out.sorted()
    }

    struct InstallPlan {
        var method: SwissBootMethod
        var installApploader = true
        var updateFirmwareFiles = true
    }

    /// Installs or updates Swiss in place from an extracted release folder.
    /// Existing settings, cheats and patches are never touched.
    static func install(release: SwissRelease, from folder: URL, to volume: URL, plan: InstallPlan,
                        existing: SwissInstallInfo?, log: (String) -> Void) async throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("swiss-stage-\(UUID().uuidString)")
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        let rev = release.revision

        func unzip(_ rel: String) async throws {
            let zip = folder.appendingPathComponent(rel)
            guard fm.fileExists(atPath: zip.path) else { throw SystemTools.Failure(message: "Release is missing \(rel)") }
            try await SystemTools.run("/usr/bin/ditto", ["-x", "-k", zip.path, staging.path])
        }
        func stage(_ rel: String, as name: String) throws {
            let src = folder.appendingPathComponent(rel)
            guard fm.fileExists(atPath: src.path) else { throw SystemTools.Failure(message: "Release is missing \(rel)") }
            let dst = staging.appendingPathComponent(name)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: dst)
            try fm.copyItem(at: src, to: dst)
        }

        switch plan.method {
        case .picoBoot: try await unzip("PicoBoot/gekkoboot/EXTRACT_TO_ROOT.zip")
        case .picoLoader: try await unzip("PicoLoader/gekkoboot/EXTRACT_TO_ROOT.zip")
        case .flippyDrive: try await unzip("FlippyDrive/EXTRACT_TO_ROOT.zip")
        case .gcLoader: try await unzip("GCLoader/EXTRACT_TO_ROOT.zip")
        case .wii: try await unzip("Wii/EXTRACT_TO_ROOT.zip")
        case .dol: try stage("DOL/swiss_r\(rev).dol", as: "swiss_r\(rev).dol")
        case .actionReplay:
            try stage("DOL/swiss_r\(rev).dol", as: "swiss_r\(rev).dol")
            try stage("ActionReplay/AUTOEXEC.DOL", as: "AUTOEXEC.DOL")
        }
        if plan.installApploader, !fm.fileExists(atPath: staging.appendingPathComponent("swiss/patches/apploader.img").path) {
            try await unzip("Apploader/EXTRACT_TO_ROOT.zip")
        }
        // Firmware images the user keeps on the card for flashing.
        var removeAfter: [URL] = []
        if plan.updateFirmwareFiles, let existing {
            for name in existing.firmwareFiles where name.lowercased().hasPrefix("swiss_r") {
                // Follow the chosen mod; for other boot methods, keep the file's own kind.
                let kind = plan.method.usesPicoFirmware ? plan.method : firmwareMethod(volume.appendingPathComponent(name))
                let src = kind == .picoLoader ? "PicoLoader/swiss_r\(rev).uf2" : "PicoBoot/swiss_r\(rev).uf2"
                try stage(src, as: "swiss_r\(rev).uf2")
                if name != "swiss_r\(rev).uf2" { removeAfter.append(volume.appendingPathComponent(name)) }
            }
        }
        // Older swiss_rNNNN.dol files are replaced by the new one.
        if plan.method == .dol || plan.method == .actionReplay {
            for name in (try? fm.contentsOfDirectory(atPath: volume.path)) ?? []
            where name.lowercased().hasPrefix("swiss_r") && name.lowercased().hasSuffix(".dol") && name != "swiss_r\(rev).dol" {
                removeAfter.append(volume.appendingPathComponent(name))
            }
        }

        // Copy staged files onto the card contiguously.
        for rel in stagedFiles(in: staging) {
            log("Writing \(rel)")
            try ContiguousCopier.copy(from: staging.appendingPathComponent(rel), to: volume.appendingPathComponent(rel))
        }
        for url in removeAfter {
            log("Removing \(url.lastPathComponent)")
            try? fm.removeItem(at: url)
            ContiguousCopier.removeAppleDouble(for: url)
        }
        // Create the settings folders Swiss expects so configs can be synced right away.
        try? fm.createDirectory(at: volume.appendingPathComponent("swiss/settings/game"), withIntermediateDirectories: true)
        // Only a hint for the next update, so failing to write it doesn't fail the install.
        let record = volume.appendingPathComponent(methodFile)
        try? plan.method.rawValue.write(to: record, atomically: false, encoding: .utf8)
        ContiguousCopier.removeAppleDouble(for: record)
    }
}

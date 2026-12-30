import Foundation

/// GameCube + Swiss.
struct GameCubePlatform: ConsolePlatform {
    var id: String { "gamecube" }
    var consoleName: String { "GameCube" }
    var loaderName: String { "Swiss" }
    var gameFileExtensions: Set<String> { DiscFormat.fileExtensions }
    var cardSystemFolders: Set<String> { ["swiss", "apps", "gbi", "mcbackup", "dcim", "system volume information", ".swissmanager"] }
    var defaultGamesFolder: String { "Games" }
    var components: [any LoaderComponent] { [SwissComponent(), GBIComponent()] }
    var storage: any StorageBackend { FATStorageBackend() }

    var gameConfig: ConfigSpec? {
        ConfigSpec(relativePathTemplate: "swiss/settings/game/{id}.ini", groups: SwissOptions.gameGroups,
                   storesOverridesOnly: true, makeNew: { SwissINI.newGame(id: $0, name: $1) })
    }

    var globalConfig: ConfigSpec? {
        ConfigSpec(relativePathTemplate: "swiss/settings/global.ini", groups: SwissOptions.globalGroups,
                   storesOverridesOnly: false, hiddenKeys: SwissOptions.internalGlobalKeys,
                   makeNew: { _, _ in SwissINI.newGlobal() })
    }

    func isLoaderFile(_ relativePath: String) -> Bool { GameScanner.isLoaderFile(relativePath) }

    func looksLikeCard(_ volume: URL) -> Bool {
        let fm = FileManager.default
        return ["swiss", "ipl.dol", "boot.dol", "boot.iso", "apps/swiss-gc"].contains {
            fm.fileExists(atPath: volume.appendingPathComponent($0).path)
        }
    }

    func readGame(_ url: URL) throws -> (metadata: DiscMetadata, artworkPNG: Data?) {
        let r = try DiscReader.read(url: url)
        return (r.metadata, r.bannerPNG)
    }

    func convertedFileName(for url: URL, metadata: DiscMetadata) -> String? {
        let shrink = DiscConverter.prefersNKit && metadata.shrinksAsNKit
        return metadata.format.isSwissBootable && !shrink ? nil : DiscConverter.isoName(for: url, isNKit: metadata.convertsToNKit)
    }

    func convert(_ url: URL, to destination: URL, progress: @escaping (Double) -> Void, isCancelled: @escaping () -> Bool) throws {
        try DiscConverter.convert(source: url, destination: destination, progress: progress, isCancelled: isCancelled)
    }
}

// MARK: - Swiss

struct SwissComponent: LoaderComponent {
    var id: String { "swiss" }
    var name: String { "Swiss" }
    var shortName: String { "Swiss" }
    var symbol: String { "sdcard.fill" }
    var isPrimary: Bool { true }
    var preservedDataDescription: String { "Settings, game configs, cheats and saves on the card are kept." }

    var installOptions: [ComponentOption] {
        [ComponentOption(id: "bootMethod", title: "Boot Method",
                         choices: SwissBootMethod.allCases.map { .init(id: $0.rawValue, title: $0.title, detail: $0.detail) },
                         defaultChoice: SwissBootMethod.picoBoot.rawValue)]
    }

    func detect(on volume: URL) async -> ComponentStatus {
        let releases = (try? await SwissReleaseService.shared.releases()) ?? []
        let info = SwissInstallService.detect(volume: volume, releases: releases)
        var label = "Not installed"
        if info.isInstalled {
            if let r = info.revision { label = "r\(r)" } else if let v = info.version { label = v } else { label = "unknown build" }
        }
        var detail = info.bootFiles.map(\.relativePath).joined(separator: ", ")
        if let v = info.version, info.revision != nil { detail = "v\(v) · " + detail }
        return ComponentStatus(isInstalled: info.isInstalled, versionLabel: label, comparableVersion: info.revision,
                               detail: detail, detectedOptions: info.method.map { ["bootMethod": $0.rawValue] } ?? [:],
                               detectionNotes: info.methodIsGuess ? ["bootMethod": "This card's files work with both PicoBoot and PicoLoader. Choose the one you have."] : [:])
    }

    func latestRelease(forceRefresh: Bool) async throws -> ComponentRelease? {
        guard let r = try await SwissReleaseService.shared.latest(forceRefresh: forceRefresh) else { return nil }
        return ComponentRelease(versionLabel: "r\(r.revision)", comparableVersion: r.revision, date: r.publishedAt, notesURL: r.htmlURL)
    }

    func install(_ release: ComponentRelease, on volume: URL, options: [String: String], current: ComponentStatus?,
                 log: @escaping @Sendable (String) -> Void, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let r = try await SwissReleaseService.shared.releases().first(where: { $0.revision == release.comparableVersion }) else {
            throw SystemTools.Failure(message: "Swiss r\(release.comparableVersion) is no longer listed on GitHub.")
        }
        let method = SwissBootMethod(rawValue: options["bootMethod"] ?? "") ?? .picoBoot
        log("Downloading Swiss r\(r.revision)")
        let folder = try await SwissReleaseService.shared.prepare(r) { p in progress(p * 0.6) }
        let existing = SwissInstallService.detect(volume: volume, releases: [r])
        try await SwissInstallService.install(release: r, from: folder, to: volume,
                                              plan: .init(method: method), existing: existing, log: log)
        MacMetadata.preventJunk(on: volume)
        progress(1)
        log("Swiss r\(r.revision) installed (\(method.title))")
    }
}

// MARK: - Game Boy Interface

struct GBIComponent: LoaderComponent {
    var id: String { "gbi" }
    var name: String { "Game Boy Interface" }
    var shortName: String { "GBI" }
    var symbol: String { "gamecontroller.fill" }
    var isPrimary: Bool { false }
    var preservedDataDescription: String { "Your GBI settings and any extra files in GBI/ are kept." }

    var installOptions: [ComponentOption] {
        [ComponentOption(id: "variant", title: "Edition", choices: [
            .init(id: "gbi", title: "Standard", detail: "Game Boy Interface"),
            .init(id: "gbihf", title: "High Fidelity", detail: "Accurate timing and colors, more demanding"),
            .init(id: "gbisr", title: "Speedrunning", detail: "Hardware-accurate timing for speedruns"),
        ], defaultChoice: "gbi")]
    }

    /// GBI releases are dated (gbi-YYYYMMDD.zip); the date is the comparable version.
    func detect(on volume: URL) async -> ComponentStatus {
        let info = GBIService.detect(volume: volume)
        var comparable: Int?
        var label = info.isInstalled ? "installed" : "Not installed"
        if let d = info.recordedDate, let n = Int(d) {
            comparable = n
            label = GBIRelease(date: d, fileName: "").displayDate
        } else if let build = info.buildRevision {
            label = "build r\(build)"
            // Map the embedded library revision to a release date if we have that release unpacked.
            if let latest = try? await GBIService.latest(),
               let latestBuild = GBIService.releaseBuildRevision(AppPaths.releases.appendingPathComponent("gbi-\(latest.date)")) {
                comparable = build >= latestBuild ? Int(latest.date) : 0
            } else {
                comparable = 0
            }
        }
        let variant = info.dolFiles.first.map { ($0 as NSString).lastPathComponent.lowercased() }
            .flatMap { name in ["gbihf", "gbisr", "gbi"].first { name.hasPrefix($0) } }
        return ComponentStatus(isInstalled: info.isInstalled, versionLabel: label, comparableVersion: comparable,
                               detail: info.dolFiles.joined(separator: ", "),
                               detectedOptions: variant.map { ["variant": $0] } ?? [:])
    }

    func latestRelease(forceRefresh: Bool) async throws -> ComponentRelease? {
        guard let r = try await GBIService.latest(), let n = Int(r.date) else { return nil }
        return ComponentRelease(versionLabel: r.displayDate, comparableVersion: n, date: nil,
                                notesURL: URL(string: "https://www.gc-forever.com/wiki/index.php?title=Game_Boy_Interface"))
    }

    func install(_ release: ComponentRelease, on volume: URL, options: [String: String], current: ComponentStatus?,
                 log: @escaping @Sendable (String) -> Void, progress: @escaping @Sendable (Double) -> Void) async throws {
        let r = GBIRelease(date: String(release.comparableVersion), fileName: "")
        log("Downloading Game Boy Interface \(r.displayDate)")
        let folder = try await GBIService.prepare(r)
        progress(0.5)
        let existing = GBIService.detect(volume: volume)
        try GBIService.install(release: r, from: folder, to: volume, existing: existing,
                               freshVariant: options["variant"] ?? "gbi", log: log)
        progress(1)
        log("GBI \(r.displayDate) installed")
    }
}

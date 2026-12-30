import Foundation
import AppKit
import Observation

enum SidebarItem: Hashable {
    case library(UUID)
    case drive(String)
}

/// Root state for the whole app.
@MainActor @Observable
final class AppModel {
    var libraries: [LibraryModel] = []
    var drives: [DriveModel] = []
    var selection: SidebarItem?
    /// Set to present the Add Library sheet (sidebar ⊕ menu or File menu).
    var addLibraryKind: Library.Kind?
    let tasks = TaskCenter()

    var latestReleases: [String: ComponentRelease] = [:]
    var releaseError: String?

    @ObservationIgnored private let monitor = DriveMonitor()
    @ObservationIgnored private var manualDrivePaths: [String] {
        get { UserDefaults.standard.stringArray(forKey: "manualDrives") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "manualDrives") }
    }

    static var isRunningTests: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    init() {
        // Unit tests host inside the app; keep the window inert so tests don't touch real cards.
        guard !Self.isRunningTests else { return }
        libraries = LibraryStore.load().map(LibraryModel.init)
        monitor.onChange = { [weak self] in self?.refreshDrives() }
        refreshDrives()
        for lib in libraries { lib.refresh() }
        selection = libraries.first.map { .library($0.id) } ?? drives.first.map { .drive($0.id) }
        Task { await refreshReleases() }
    }

    /// Lets the user pick a volume or folder that holds a loader install and adds it to the sidebar.
    func chooseDriveToAdd() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Add"
        panel.message = "Choose an SD card (or a folder) that holds a \(Platforms.current.loaderName) install."
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        if panel.runModal() == .OK, let url = panel.url { addDrive(at: url) }
    }

    // MARK: Lookup

    func library(_ id: UUID) -> LibraryModel? { libraries.first { $0.id == id } }
    func drive(_ id: String) -> DriveModel? { drives.first { $0.id == id } }

    // MARK: Libraries

    func addLibrary(_ lib: Library) {
        let model = LibraryModel(library: lib)
        libraries.append(model)
        persistLibraries()
        try? FileManager.default.createDirectory(at: lib.configFolder, withIntermediateDirectories: true)
        model.refresh()
        selection = .library(lib.id)
    }

    func removeLibrary(_ id: UUID) {
        libraries.removeAll { $0.id == id }
        persistLibraries()
        if selection == .library(id) { selection = libraries.first.map { .library($0.id) } }
    }

    func renameLibrary(_ id: UUID, to name: String) {
        library(id)?.library.name = name
        persistLibraries()
    }

    func persistLibraries() { LibraryStore.save(libraries.map(\.library)) }

    // MARK: Drives

    func refreshDrives() {
        var urls = DriveMonitor.candidateVolumes()
        for p in manualDrivePaths where FileManager.default.fileExists(atPath: p) {
            let u = URL(fileURLWithPath: p, isDirectory: true)
            if !urls.contains(where: { $0.path == u.path }) { urls.append(u) }
        }
        let manual = Set(manualDrivePaths)
        var next: [DriveModel] = []
        for url in urls {
            if let existing = drives.first(where: { $0.url.path == url.path }) {
                next.append(existing)
            } else if let info = DriveInfo.make(url: url, manual: manual.contains(url.path)) {
                let d = DriveModel(info: info)
                d.refreshInfo()
                d.collection.scan()
                next.append(d)
            }
        }
        drives = next.sorted { $0.info.name.localizedStandardCompare($1.info.name) == .orderedAscending }
        if case .drive(let id) = selection, drive(id) == nil {
            selection = libraries.first.map { .library($0.id) } ?? drives.first.map { .drive($0.id) }
        }
    }

    func addDrive(at url: URL) {
        var paths = manualDrivePaths
        if !paths.contains(url.path) { paths.append(url.path) }
        manualDrivePaths = paths
        refreshDrives()
        selection = .drive(url.path)
    }

    func forgetDrive(_ drive: DriveModel) {
        manualDrivePaths.removeAll { $0 == drive.url.path }
        refreshDrives()
    }

    /// Cleans macOS junk off the card, puts the opt-out markers in place, then unmounts and ejects it.
    func unmount(_ drive: DriveModel) {
        let url = drive.url
        let name = drive.info.name
        tasks.start("Unmounting \(name)", symbol: "eject") { job in
            job.append("Removing macOS metadata files")
            let result = await Task.detached { MacMetadata.cleanAndProtect(url) }.value
            job.append("Removed \(result.removed) metadata item\(result.removed == 1 ? "" : "s")")
            job.append("Unmounting")
            try await Task.detached {
                try await FileManager.default.unmountVolume(at: url, options: [.allPartitionsAndEjectDisk])
            }.value
            job.append("\(name) can be removed safely")
        }
    }

    // MARK: Loader components

    var platform: any ConsolePlatform { Platforms.current }

    func refreshReleases(force: Bool = false) async {
        var latest: [String: ComponentRelease] = [:]
        var errors: [String] = []
        for c in platform.components {
            do {
                if let r = try await c.latestRelease(forceRefresh: force) { latest[c.id] = r }
            } catch {
                errors.append("\(c.shortName): \(error.localizedDescription)")
            }
        }
        latestReleases = latest
        releaseError = errors.isEmpty ? nil : "Could not check for updates (\(errors.joined(separator: "; ")))"
        for d in drives { d.refreshInfo() }
    }

    func updateAvailable(_ component: any LoaderComponent, on drive: DriveModel) -> Bool {
        component.updateAvailable(status: drive.components[component.id], latest: latestReleases[component.id])
    }

    func anyUpdateAvailable(_ drive: DriveModel) -> Bool {
        platform.components.contains { updateAvailable($0, on: drive) }
    }

    /// Installs or updates a component in place.
    func install(_ component: any LoaderComponent, on drive: DriveModel, options: [String: String]) {
        guard let release = latestReleases[component.id] else {
            tasks.lastError = "No \(component.name) release is available. Check your internet connection."
            return
        }
        let current = drive.components[component.id]
        let verb = current?.isInstalled == true ? "Updating" : "Installing"
        let url = drive.url
        tasks.start("\(verb) \(component.shortName) \(release.versionLabel) on \(drive.info.name)", symbol: component.symbol) { job in
            try await FreeSpaceProbe.with(volume: url, log: { job.append($0) }) {
                try await component.install(release, on: url, options: options, current: current,
                                            log: { line in Task { @MainActor in job.append(line) } },
                                            progress: { p in Task { @MainActor in job.progress = p } })
            }
            _ = await Task.detached { MacMetadata.clean(url) }.value
            drive.refreshInfo()
        }
    }

    // MARK: Games

    /// Two-way sync between a library and a card: card games missing from the library are
    /// copied in (when `importFromCard`), then `games` missing from the card are installed,
    /// and Swiss settings are synced both ways.
    func sync(games: [Game], from library: LibraryModel, to drive: DriveModel, importFromCard: Bool) {
        let verify = UserDefaults.standard.bool(forKey: "verifyFullChecksum")
        tasks.start("Syncing \(library.library.name) with \(drive.info.name)", symbol: "arrow.triangle.2.circlepath") { job in
            try await Self.waitForScans(library: library, drive: drive, job: job)
            if importFromCard {
                let imports = GameInstaller.importPlan(from: drive, to: library)
                if !imports.isEmpty {
                    try await GameInstaller.runImport(imports, library: library, drive: drive, job: job)
                    library.collection.scan()
                }
            }
            job.append("Comparing \(games.count) game\(games.count == 1 ? "" : "s") with the card")
            let plan = try await GameInstaller.plan(games: games, to: drive, verify: verify)
            let url = drive.url
            try await FreeSpaceProbe.with(volume: url, log: { job.append($0) }) {
                try await GameInstaller.run(plan, library: library, drive: drive, job: job)
            }
            _ = await Task.detached { MacMetadata.clean(url) }.value
            drive.collection.scan()
            if let info = DriveInfo.make(url: drive.url, manual: drive.info.isManuallyAdded) { drive.info = info }
        }
    }

    /// Matching needs every disc's metadata; a game still being read is only known by file name.
    private static func waitForScans(library: LibraryModel?, drive: DriveModel, job: BackgroundJob) async throws {
        func busy(_ c: GameCollection) -> Bool { c.isScanning || c.pendingReads > 0 }
        if busy(drive.collection) || library.map({ busy($0.collection) }) == true {
            job.append("Waiting for games to finish loading")
            while busy(drive.collection) || library.map({ busy($0.collection) }) == true {
                if job.isCancelled { throw DiscError.cancelled }
                try await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    func install(games: [Game], from library: LibraryModel, to drive: DriveModel) {
        let verify = UserDefaults.standard.bool(forKey: "verifyFullChecksum")
        tasks.start("Installing to \(drive.info.name)", symbol: "square.and.arrow.down") { job in
            try await Self.waitForScans(library: nil, drive: drive, job: job)
            job.append("Comparing \(games.count) game\(games.count == 1 ? "" : "s") with the card")
            let plan = try await GameInstaller.plan(games: games, to: drive, verify: verify)
            let url = drive.url
            try await FreeSpaceProbe.with(volume: url, log: { job.append($0) }) {
                try await GameInstaller.run(plan, library: library, drive: drive, job: job)
            }
            _ = await Task.detached { MacMetadata.clean(url) }.value
            drive.collection.scan()
            if let info = DriveInfo.make(url: drive.url, manual: drive.info.isManuallyAdded) { drive.info = info }
        }
    }

    func convert(_ game: Game, in library: LibraryModel) {
        tasks.start("Converting \(game.title)", symbol: "arrow.triangle.2.circlepath") { job in
            let out = library.library.convertedFolder
                .appendingPathComponent((game.relativePath as NSString).deletingLastPathComponent)
                .appendingPathComponent(game.convertedFileName)
            let cancelled = job.cancellationCheck
            if game.metadata?.convertsToNKit == true && game.metadata?.isNKit == false {
                job.append("Writing NKit, then checking it rebuilds the original disc")
            }
            try await Task.detached(priority: .userInitiated) {
                try DiscConverter.convert(source: game.url, destination: out, progress: { p in
                    Task { @MainActor in job.progress = p }
                }, isCancelled: cancelled)
            }.value
            // A copy in the other format (made before the setting changed) is replaced.
            if let old = game.convertedURL, old.path != out.path { try? FileManager.default.removeItem(at: old) }
            job.append("Saved \(out.lastPathComponent) (\(ByteFormat.string(out.fileSize)))")
            library.collection.refreshConverted()
        }
    }

    /// Converts every game that Swiss can't boot directly or that NKit would shrink.
    func convertAll(in library: LibraryModel) {
        for g in library.collection.games where g.needsConversion && g.convertedURL == nil && g.canConvert {
            convert(g, in: library)
        }
    }

    func deleteFromDrive(_ games: [Game], drive: DriveModel) {
        for g in games {
            try? FileManager.default.removeItem(at: g.url)
            ContiguousCopier.removeAppleDouble(for: g.url)
        }
        drive.collection.scan()
        if let info = DriveInfo.make(url: drive.url, manual: drive.info.isManuallyAdded) { drive.info = info }
    }

    /// Copies games from a card into a library (e.g. to adopt an existing card's collection).
    func copyToLibrary(_ games: [Game], from drive: DriveModel, to library: LibraryModel) {
        tasks.start("Copying to \(library.library.name)", symbol: "square.and.arrow.up") { job in
            try await Self.waitForScans(library: library, drive: drive, job: job)
            let items = GameInstaller.importPlan(from: drive, to: library, games: games)
            let unidentified = games.filter { $0.metadata == nil }.count
            let present = games.count - items.count - unidentified
            if present > 0 { job.append("\(present) game\(present == 1 ? " is" : "s are") already in \(library.library.name)") }
            if unidentified > 0 { job.append("Skipped \(unidentified) file\(unidentified == 1 ? "" : "s") that could not be read as a disc") }
            try await GameInstaller.runImport(items, library: library, drive: drive, job: job)
            library.collection.scan()
        }
    }

    // MARK: Card health

    func analyzeFragmentation(_ drive: DriveModel) {
        guard let bsd = drive.info.bsdName else {
            tasks.lastError = "Could not find the device for \(drive.info.name)."
            return
        }
        tasks.start("Checking \(drive.info.name) for fragmentation", symbol: "stethoscope") { job in
            job.append("Reading file allocation table")
            let report = try await HelperCommand.analyze(device: "/dev/\(bsd)")
            drive.fragmentation = report
            drive.fragmentationDate = Date()
            let bad = report.fragmentedFiles.count
            job.append(bad == 0 ? "No fragmented files" : "\(bad) fragmented file\(bad == 1 ? "" : "s")")
        }
    }

    /// Rewrites fragmented files. Each new copy is written next to the original, placed in one
    /// free run, and verified; only then is the original deleted and the copy renamed.
    /// Writing first means the placement never depends on just-freed clusters, and the
    /// original stays on the card until its replacement is known to be good.
    func defragmentFiles(_ drive: DriveModel, paths: [String]) {
        tasks.start("Defragmenting \(drive.info.name)", symbol: "square.stack.3d.down.forward") { [weak self] job in
            let cancelled = job.cancellationCheck
            try await FreeSpaceProbe.with(volume: drive.url, required: true, log: { job.append($0) }) {
            for (i, rel) in paths.enumerated() {
                if job.isCancelled { throw DiscError.cancelled }
                let src = drive.url.appendingPathComponent(rel)
                let copy = src.deletingLastPathComponent().appendingPathComponent(".\(src.lastPathComponent).rewrite")
                job.append("Rewriting \(src.lastPathComponent) (\(i + 1) of \(paths.count))")
                job.progress = Double(i) / Double(paths.count)
                try await Task.detached {
                    do {
                        try ContiguousCopier.copy(from: src, to: copy, isCancelled: cancelled)
                        guard try Fingerprint.full(src) == Fingerprint.full(copy) else {
                            throw SystemTools.Failure(message: "Verification failed for \(src.lastPathComponent); the original was kept.")
                        }
                    } catch {
                        try? FileManager.default.removeItem(at: copy)
                        throw error
                    }
                    try FileManager.default.removeItem(at: src)
                    guard rename(copy.path, src.path) == 0 else {
                        throw SystemTools.Failure(message: "Could not rename the rewritten copy of \(src.lastPathComponent): \(String(cString: strerror(errno))). It is on the card as \(copy.lastPathComponent).")
                    }
                    ContiguousCopier.removeAppleDouble(for: copy)
                    ContiguousCopier.removeAppleDouble(for: src)
                }.value
            }
            }
            job.append("Rewrote \(paths.count) file\(paths.count == 1 ? "" : "s")")
            self?.analyzeFragmentation(drive)
        }
    }

    /// Backs up the whole card, formats it with Swiss-optimized settings and restores
    /// every file sequentially. This removes all fragmentation, including free space.
    func rebuildCard(_ drive: DriveModel, options: SDFormatter.Options) {
        let info = drive.info
        tasks.start("Rebuilding \(info.name)", symbol: "arrow.clockwise.circle") { [weak self] job in
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let backup = AppPaths.cardBackups.appendingPathComponent("\(info.name) \(stamp)")
            let cancelled = job.cancellationCheck
            job.append("Backing up \(info.name) to \(backup.path)")
            let files = try await Task.detached { try CardBackup.copyTree(from: info.url, to: backup, isCancelled: cancelled) { p in
                Task { @MainActor in job.progress = p * 0.45 }
            } }.value
            job.append("Backed up \(files) files")
            let partition = try await SDFormatter.format(drive: info, options: options) { line in job.append(line) }
            job.progress = 0.5
            let mount = await AppModel.waitForMount(partition)
            guard let mount else { throw SystemTools.Failure(message: "The card did not remount. Your files are safe in \(backup.path).") }
            job.append("Restoring files")
            _ = try await Task.detached { try CardBackup.copyTree(from: backup, to: mount, isCancelled: cancelled) { p in
                Task { @MainActor in job.progress = 0.5 + p * 0.5 }
            } }.value
            let markers = MacMetadata.preventJunk(on: mount)
            job.append("Disabled macOS metadata (\(markers.joined(separator: ", ")))")
            job.append("Rebuild complete. Backup kept at \(backup.path)")
            self?.refreshDrives()
        }
    }

    func formatCard(_ drive: DriveModel, options: SDFormatter.Options) {
        let info = drive.info
        tasks.start("Formatting \(info.name)", symbol: "sdcard") { [weak self] job in
            let partition = try await SDFormatter.format(drive: info, options: options) { line in job.append(line) }
            if let mount = await AppModel.waitForMount(partition) {
                let markers = MacMetadata.preventJunk(on: mount)
                job.append("Disabled macOS metadata (\(markers.joined(separator: ", ")))")
            }
            self?.refreshDrives()
        }
    }

    func cleanMacMetadata(_ drive: DriveModel) {
        let url = drive.url
        tasks.start("Removing macOS metadata from \(drive.info.name)", symbol: "trash") { job in
            let r = await Task.detached { MacMetadata.cleanAndProtect(url) }.value
            job.append("Removed \(r.removed) item\(r.removed == 1 ? "" : "s"); markers: \(r.markers.joined(separator: ", "))")
        }
    }
}

extension AppModel {
    /// Waits up to 20 seconds for a freshly formatted partition to mount.
    static func waitForMount(_ partition: String) async -> URL? {
        for _ in 0..<40 {
            if let m = await SDFormatter.mountPoint(of: partition) { return m }
            try? await Task.sleep(for: .milliseconds(500))
        }
        return nil
    }
}

enum CardBackup {
    /// Copies a folder tree file by file (sequential, contiguous), skipping macOS metadata.
    /// Returns the number of files copied.
    static func copyTree(from src: URL, to dst: URL, isCancelled: @escaping () -> Bool,
                         progress: @escaping (Double) -> Void) throws -> Int {
        let fm = FileManager.default
        let skip: Set<String> = [".fseventsd", ".Spotlight-V100", ".Trashes", ".TemporaryItems", ".DS_Store"]
        var files: [(URL, String, UInt64)] = []
        guard let e = fm.enumerator(at: src, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) else { return 0 }
        for case let url as URL in e {
            let name = url.lastPathComponent
            if skip.contains(name) || name.hasPrefix("._") { if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { e.skipDescendants() }; continue }
            let v = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            guard let rel = url.path(relativeTo: src) else { continue }
            if v.isDirectory == true {
                try ContiguousCopier.createDirectories(dst.appendingPathComponent(rel))
            } else {
                files.append((url, rel, UInt64(v.fileSize ?? 0)))
            }
        }
        // System files first so the boot loader sits at the start of the card.
        files.sort { a, b in
            let pa = a.1.hasPrefix("swiss") || !a.1.contains("/"), pb = b.1.hasPrefix("swiss") || !b.1.contains("/")
            return pa != pb ? pa : a.1 < b.1
        }
        let total = max(files.reduce(UInt64(0)) { $0 + $1.2 }, 1)
        var done: UInt64 = 0
        for (url, rel, size) in files {
            if isCancelled() { throw DiscError.cancelled }
            try ContiguousCopier.copy(from: url, to: dst.appendingPathComponent(rel), progress: { w in
                progress(Double(done + UInt64(w)) / Double(total))
            }, isCancelled: isCancelled)
            guard dst.appendingPathComponent(rel).fileSize == size else {
                throw SystemTools.Failure(message: "Size mismatch after copying \(rel)")
            }
            done += size
        }
        return files.count
    }
}

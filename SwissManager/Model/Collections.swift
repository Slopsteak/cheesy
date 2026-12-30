import Foundation
import Observation

/// Games found under a folder, scanned progressively with cached metadata.
@MainActor @Observable
final class GameCollection {
    var root: URL
    let isCard: Bool
    /// Library only: where converted copies live.
    var convertedFolder: URL?
    var games: [Game] = []
    var isScanning = false
    var pendingReads = 0
    var error: String?
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    init(root: URL, isCard: Bool, convertedFolder: URL? = nil) {
        self.root = root
        self.isCard = isCard
        self.convertedFolder = convertedFolder
    }

    var totalSize: UInt64 { games.reduce(0) { $0 + $1.fileSize } }

    func scan() {
        scanTask?.cancel()
        let root = self.root
        let isCard = self.isCard
        isScanning = true
        error = nil
        scanTask = Task { [weak self] in
            let records = await Task.detached(priority: .userInitiated) {
                GameScanner.listFiles(root: root, skipSystemFolders: isCard)
            }.value
            guard let self, !Task.isCancelled else { return }
            if records.isEmpty && !FileManager.default.fileExists(atPath: root.path) {
                self.error = "The folder is not available."
            }
            // Pass 1: instant listing from cache.
            var list: [Game] = []
            var uncached: [GameScanner.FileRecord] = []
            for r in records {
                let (g, hit) = await GameScanner.cachedGame(r)
                list.append(self.attachConverted(g))
                if !hit { uncached.append(r) }
            }
            self.games = list.filter { $0.metadata != nil || !$0.isNotADisc }
            self.pendingReads = uncached.count
            // Pass 2: read new/changed discs (sequentially for cards to avoid seek storms).
            let width = isCard ? 1 : 4
            await withTaskGroup(of: Game.self) { group in
                var it = uncached.makeIterator()
                for _ in 0..<width { if let r = it.next() { group.addTask { await GameScanner.readGame(r) } } }
                for await g in group {
                    if Task.isCancelled { break }
                    self.update(g)
                    self.pendingReads -= 1
                    if let r = it.next() { group.addTask { await GameScanner.readGame(r) } }
                }
            }
            self.isScanning = false
            self.pendingReads = 0
        }
    }

    private func update(_ game: Game) {
        let g = attachConverted(game)
        if let i = games.firstIndex(where: { $0.id == g.id }) {
            if g.isNotADisc { games.remove(at: i) } else { games[i] = g }
        } else if !g.isNotADisc {
            games.append(g)
        }
    }

    func attachConverted(_ game: Game) -> Game {
        var g = game
        guard let folder = convertedFolder else { return g }
        let dir = (g.relativePath as NSString).deletingLastPathComponent
        let names = [g.convertedFileName] + (g.alternateConvertedFileName.map { [$0] } ?? [])
        g.convertedURL = names.lazy
            .map { folder.appendingPathComponent(dir).appendingPathComponent($0) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        return g
    }

    func refreshConverted() {
        games = games.map(attachConverted)
    }
}

extension Game {
    /// Files with a disc extension that turned out not to be GameCube discs are hidden.
    var isNotADisc: Bool { metadata == nil && error == DiscError.notAGameCubeDisc.errorDescription }
}

@MainActor @Observable
final class LibraryModel: @MainActor Identifiable {
    var library: Library
    let collection: GameCollection
    var id: UUID { library.id }
    var isMounting = false

    init(library: Library) {
        self.library = library
        self.collection = GameCollection(root: library.url, isCard: false, convertedFolder: library.convertedFolder)
    }

    /// Mounts an SMB share if needed, then scans.
    func refresh() {
        if library.kind == .smb, !library.isReachable, let smb = library.smbURL {
            isMounting = true
            Task {
                defer { isMounting = false }
                do {
                    let mount = try await SMBMounter.mount(smb)
                    let sub = library.smbSubpath ?? ""
                    library.path = sub.isEmpty ? mount.path : mount.appendingPathComponent(sub).path
                    collection.root = library.url
                    collection.convertedFolder = library.convertedFolder
                    collection.scan()
                } catch {
                    collection.error = error.localizedDescription
                }
            }
        } else {
            collection.scan()
        }
    }

    func configURL(for configID: String) -> URL { library.configFolder.appendingPathComponent("\(configID).ini") }
}

@MainActor @Observable
final class DriveModel: @MainActor Identifiable {
    var info: DriveInfo
    let collection: GameCollection
    /// Installed state of each loader component (keyed by component id).
    var components: [String: ComponentStatus] = [:]
    var fragmentation: FragmentationReport?
    var fragmentationDate: Date?
    var id: String { info.id }

    init(info: DriveInfo) {
        self.info = info
        self.collection = GameCollection(root: info.url, isCard: true)
    }

    var url: URL { info.url }
    var platform: any ConsolePlatform { Platforms.current }

    /// The primary loader (Swiss) is installed.
    var hasLoader: Bool {
        platform.components.filter(\.isPrimary).contains { components[$0.id]?.isInstalled == true }
    }

    /// Folder new games are copied into: an existing games folder (any case) or the platform default.
    var gamesFolder: URL {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        let wanted = platform.defaultGamesFolder.lowercased()
        if let existing = items.first(where: { $0.lowercased() == wanted }) { return url.appendingPathComponent(existing) }
        return url.appendingPathComponent(platform.defaultGamesFolder)
    }

    var globalConfigURL: URL? { platform.globalConfig.map { url.appendingPathComponent($0.relativePath()) } }
    func configURL(for configID: String) -> URL? {
        platform.gameConfig.map { url.appendingPathComponent($0.relativePath(for: configID)) }
    }

    func refreshInfo() {
        if let updated = DriveInfo.make(url: info.url, manual: info.isManuallyAdded) { info = updated }
        let url = info.url
        let comps = platform.components
        Task {
            var result: [String: ComponentStatus] = [:]
            for c in comps { result[c.id] = await c.detect(on: url) }
            components = result
        }
    }
}

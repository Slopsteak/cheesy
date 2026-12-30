import Foundation

/// Plans and performs copying library games onto a Swiss card.
enum GameInstaller {
    enum Action: Hashable {
        case copy(destination: URL)
        case replace(existing: URL, destination: URL)
        case skip(reason: String)
    }

    struct Item: Identifiable, Hashable {
        var game: Game
        var action: Action
        var needsConversion: Bool
        var id: String { game.id }
    }

    struct Plan {
        var items: [Item]
        var bytesToWrite: UInt64
        var bytesFreed: UInt64
        var copyCount: Int { items.filter { if case .skip = $0.action { return false }; return true }.count }
        var skipCount: Int { items.count - copyCount }
    }

    /// Decides, per game, whether to copy, replace an older copy, or skip an identical one.
    @MainActor
    static func plan(games: [Game], to drive: DriveModel, verify: Bool) async throws -> Plan {
        let cardGames = drive.collection.games
        let byKey = Dictionary(grouping: cardGames, by: \.matchKey)
        let gamesFolder = drive.gamesFolder
        var items: [Item] = []
        var bytes: UInt64 = 0
        var freed: UInt64 = 0
        for g in games {
            if let m = g.metadata, !m.format.isSwissBootable, g.convertedURL == nil, !m.format.isConvertible {
                items.append(Item(game: g, action: .skip(reason: "\(m.format.displayName) cannot be converted"), needsConversion: false))
                continue
            }
            let needsConversion = g.needsConversion && g.convertedURL == nil
            let destination = gamesFolder.appendingPathComponent(g.installRelativePath)
            let existing = byKey[g.matchKey]?.first ?? cardGames.first { $0.url.path == destination.path }
            if let existing {
                if needsConversion, g.convertedFileName.lowercased().hasSuffix(".nkit.iso"), existing.metadata?.isNKit == true {
                    items.append(Item(game: g, action: .skip(reason: "Already on card as NKit"), needsConversion: false))
                    continue
                }
                if !needsConversion {
                    let same = try await isSameFile(g.installSource, existing.url, verify: verify)
                    if same {
                        items.append(Item(game: g, action: .skip(reason: "Already on card"), needsConversion: false))
                        continue
                    }
                }
                let size = g.installSizeEstimate
                bytes += size
                freed += existing.fileSize
                let dest = existing.url.deletingLastPathComponent().appendingPathComponent(
                    needsConversion ? g.convertedFileName : g.installFileName)
                items.append(Item(game: g, action: .replace(existing: existing.url, destination: dest), needsConversion: needsConversion))
            } else {
                bytes += g.installSizeEstimate
                let dest = needsConversion
                    ? destination.deletingLastPathComponent().appendingPathComponent(g.convertedFileName)
                    : destination
                items.append(Item(game: g, action: .copy(destination: dest), needsConversion: needsConversion))
            }
        }
        return Plan(items: items, bytesToWrite: bytes, bytesFreed: freed)
    }

    static func isSameFile(_ a: URL, _ b: URL, verify: Bool) async throws -> Bool {
        guard a.fileSize == b.fileSize else { return false }
        let fa = try await GameScanner.fingerprint(of: a)
        let fb = try await GameScanner.fingerprint(of: b)
        guard fa == fb else { return false }
        if verify {
            return try await Task.detached { try Fingerprint.full(a) == Fingerprint.full(b) }.value
        }
        return true
    }

    /// Two-way sync of per-game Swiss settings; the most recently modified file wins.
    /// Returns a description of what changed, if anything.
    @MainActor @discardableResult
    static func syncConfig(configID: String, library: LibraryModel, drive: DriveModel) -> String? {
        let fm = FileManager.default
        let libURL = library.configURL(for: configID)
        guard let cardURL = drive.configURL(for: configID) else { return nil }
        let libDate = libURL.modificationDate
        let cardDate = cardURL.modificationDate
        func copy(_ from: URL, _ to: URL, _ date: Date?) throws {
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try Data(contentsOf: from)
            try data.write(to: to, options: .atomic)
            if let date { try? fm.setAttributes([.modificationDate: date], ofItemAtPath: to.path) }
            ContiguousCopier.removeAppleDouble(for: to)
        }
        do {
            switch (libDate, cardDate) {
            case let (l?, c?) where abs(l.timeIntervalSince(c)) < 2:
                return nil // FAT stores times with 2-second precision
            case let (l?, c?) where l > c:
                try copy(libURL, cardURL, l); return "Updated \(configID).ini on card"
            case let (l?, c?) where c > l:
                try copy(cardURL, libURL, c); return "Updated \(configID).ini in library"
            case let (l?, nil):
                try copy(libURL, cardURL, l); return "Copied \(configID).ini to card"
            case let (nil, c?):
                try copy(cardURL, libURL, c); return "Saved \(configID).ini to library"
            default:
                return nil
            }
        } catch {
            return "Config sync failed for \(configID): \(error.localizedDescription)"
        }
    }

    /// Runs a plan, converting where needed. Converted images are kept in the library's internal folder.
    @MainActor
    static func run(_ plan: Plan, library: LibraryModel, drive: DriveModel, job: BackgroundJob) async throws {
        let toCopy = plan.items.filter { if case .skip = $0.action { return false }; return true }
        let totalBytes = max(plan.bytesToWrite, 1)
        var doneBytes: UInt64 = 0
        let cancelled = job.cancellationCheck

        let free = drive.url.availableCapacity
        if plan.bytesToWrite > free + plan.bytesFreed {
            throw SystemTools.Failure(message: "Not enough space: \(ByteFormat.string(plan.bytesToWrite)) needed, \(ByteFormat.string(free + plan.bytesFreed)) available.")
        }

        for (index, item) in toCopy.enumerated() {
            if job.isCancelled { throw DiscError.cancelled }
            var source = item.game.installSource
            if item.needsConversion {
                let out = library.library.convertedFolder
                    .appendingPathComponent((item.game.relativePath as NSString).deletingLastPathComponent)
                    .appendingPathComponent(item.game.convertedFileName)
                job.append("Converting \(item.game.title) to \(item.game.metadata?.convertsToNKit == true ? "NKit" : "ISO")")
                let base = doneBytes
                let platform = drive.platform
                try await Task.detached(priority: .userInitiated) {
                    try platform.convert(item.game.url, to: out, progress: { p in
                        Task { @MainActor in job.progress = (Double(base) + p * 0.3 * Double(item.game.metadata?.discSize ?? 1)) / Double(totalBytes) }
                    }, isCancelled: cancelled)
                }.value
                source = out
                library.collection.refreshConverted()
            }
            let destination: URL
            switch item.action {
            case .copy(let d): destination = d
            case .replace(let existing, let d):
                job.append("Removing old copy of \(item.game.title)")
                try? FileManager.default.removeItem(at: existing)
                ContiguousCopier.removeAppleDouble(for: existing)
                destination = d
            case .skip: continue
            }
            job.append("Copying \(item.game.title) (\(index + 1) of \(toCopy.count))")
            let base = doneBytes
            let storage = drive.platform.storage
            try await Task.detached(priority: .userInitiated) {
                try storage.copy(from: source, to: destination, progress: { written in
                    Task { @MainActor in job.progress = Double(base + UInt64(written)) / Double(totalBytes) }
                }, isCancelled: cancelled)
            }.value
            doneBytes += source.fileSize
            if let id = item.game.metadata?.configID, let msg = syncConfig(configID: id, library: library, drive: drive) {
                job.append(msg)
            }
        }
        // Sync configs for skipped (already present) games too.
        for item in plan.items {
            if case .skip = item.action, let id = item.game.metadata?.configID,
               let msg = syncConfig(configID: id, library: library, drive: drive) {
                job.append(msg)
            }
        }
        job.append("Installed \(toCopy.count) game\(toCopy.count == 1 ? "" : "s"), skipped \(plan.skipCount)")
    }

    // MARK: Card to library

    /// A game on the card that isn't in the library, and where it goes in the library.
    struct ImportItem: Identifiable, Hashable {
        var game: Game
        var destination: URL
        var id: String { game.id }
    }

    /// Card games missing from the library (matched by disc ID, disc number and revision, so a
    /// converted ISO on the card matches its RVZ/GCZ original). Only identified discs are
    /// imported. Each keeps its folder below the card's games folder.
    @MainActor
    static func importPlan(from drive: DriveModel, to library: LibraryModel, games: [Game]? = nil) -> [ImportItem] {
        let inLibrary = Set(library.collection.games.map(\.matchKey))
        let gamesFolder = drive.gamesFolder.path(relativeTo: drive.url) ?? drive.platform.defaultGamesFolder
        var seen = Set<String>()
        return (games ?? drive.collection.games).compactMap { g in
            guard g.metadata != nil, !inLibrary.contains(g.matchKey), seen.insert(g.matchKey).inserted else { return nil }
            let rel = libraryRelativePath(forCardPath: g.relativePath, gamesFolder: gamesFolder)
            return ImportItem(game: g, destination: library.library.url.appendingPathComponent(rel))
        }
    }

    /// "Games/Pokemon/X.iso" on the card becomes "Pokemon/X.iso" in the library.
    static func libraryRelativePath(forCardPath path: String, gamesFolder: String) -> String {
        let prefix = gamesFolder.lowercased() + "/"
        return path.lowercased().hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    /// Copies card games into the library and syncs their Swiss settings. Never overwrites a
    /// library file. Returns how many games were copied.
    @MainActor @discardableResult
    static func runImport(_ items: [ImportItem], library: LibraryModel, drive: DriveModel, job: BackgroundJob) async throws -> Int {
        guard !items.isEmpty else { return 0 }
        let root = library.library.url
        guard FileManager.default.fileExists(atPath: root.path) else {
            throw SystemTools.Failure(message: "\(library.library.name) is not available. Connect it and try again.")
        }
        let total = items.reduce(UInt64(0)) { $0 + $1.game.fileSize }
        let free = root.availableCapacity
        if free > 0, total > free {
            throw SystemTools.Failure(message: "Not enough space in \(library.library.name): \(ByteFormat.string(total)) needed, \(ByteFormat.string(free)) available.")
        }
        let cancelled = job.cancellationCheck
        var done: UInt64 = 0
        var copied = 0
        for (i, item) in items.enumerated() {
            if job.isCancelled { throw DiscError.cancelled }
            let dest = item.destination
            if FileManager.default.fileExists(atPath: dest.path) {
                job.append(dest.fileSize == item.game.fileSize
                           ? "\(item.game.title) is already in \(library.library.name)"
                           : "Skipped \(item.game.title): a different file named \(dest.lastPathComponent) is already in the library")
            } else {
                job.append("Copying \(item.game.title) to \(library.library.name) (\(i + 1) of \(items.count))")
                let base = done
                let source = item.game.url
                try await Task.detached(priority: .userInitiated) {
                    try ContiguousCopier.copy(from: source, to: dest, progress: { w in
                        Task { @MainActor in job.progress = Double(base + UInt64(w)) / Double(max(total, 1)) }
                    }, isCancelled: cancelled)
                }.value
                copied += 1
            }
            done += item.game.fileSize
            if let id = item.game.metadata?.configID, let msg = syncConfig(configID: id, library: library, drive: drive) {
                job.append(msg)
            }
        }
        job.append("Copied \(copied) game\(copied == 1 ? "" : "s") from \(drive.info.name) to \(library.library.name)")
        return copied
    }
}

extension URL {
    /// This URL's path relative to `base`, e.g. "swiss/patches/apploader.img".
    ///
    /// Resolves symlinks on both sides first, so `/var/...` and `/private/var/...`
    /// (temporary folders) still match. Returns nil if `self` isn't inside `base`.
    func path(relativeTo base: URL) -> String? {
        // Fast path: enumerators hand back URLs built from `base`, so the prefix usually matches as-is.
        let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
        if path.hasPrefix(prefix), path.count > prefix.count { return String(path.dropFirst(prefix.count)) }
        func normalized(_ u: URL) -> [String] {
            var c = u.standardizedFileURL.resolvingSymlinksInPath().pathComponents
            // /var, /tmp and /etc are symlinks into /private; compare without it.
            if c.count > 2, c[1] == "private", ["var", "tmp", "etc"].contains(c[2]) { c.remove(at: 1) }
            return c
        }
        let me = normalized(self)
        let root = normalized(base)
        guard me.count > root.count, Array(me.prefix(root.count)) == root else { return nil }
        return me.dropFirst(root.count).joined(separator: "/")
    }

    var fileSize: UInt64 { UInt64((try? resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    var modificationDate: Date? { try? resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
    var availableCapacity: UInt64 {
        let v = try? resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return UInt64(v?.volumeAvailableCapacity ?? 0)
    }
}

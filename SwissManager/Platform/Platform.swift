import Foundation

// MARK: - Platform abstraction
//
// Everything console-specific lives behind these protocols so another platform
// (for example PS2 with the PSBBN soft-mod) can be added without touching the UI:
//
//   ConsolePlatform   what a game file is, how to read its metadata, where the
//                     card keeps games and settings, which loader components exist.
//   LoaderComponent   a piece of software installed on the card (Swiss, GBI, …)
//                     with detection, release lookup and install/update.
//   ConfigSpec        a settings file format and its option schema.
//
// Storage today is a mounted FAT/exFAT volume written through ContiguousCopier.
// A platform whose card uses another file system (PSBBN uses APA/PFS on a hard
// drive) would provide its own `StorageBackend`.

/// Describes one console + homebrew loader ecosystem.
protocol ConsolePlatform: Sendable {
    var id: String { get }
    var consoleName: String { get }        // "GameCube"
    var loaderName: String { get }         // "Swiss" — names the sidebar section
    var gameFileExtensions: Set<String> { get }
    /// Top-level card folders that never contain games.
    var cardSystemFolders: Set<String> { get }
    /// Folder (relative to the card root) new games are written to.
    var defaultGamesFolder: String { get }
    var components: [any LoaderComponent] { get }
    var gameConfig: ConfigSpec? { get }
    var globalConfig: ConfigSpec? { get }
    var storage: any StorageBackend { get }

    /// Files under the card root that look like games but are loader files.
    func isLoaderFile(_ relativePath: String) -> Bool
    /// Whether a mounted volume looks like a card for this platform.
    func looksLikeCard(_ volume: URL) -> Bool
    /// Reads metadata (and banner art as PNG) from a game file.
    func readGame(_ url: URL) throws -> (metadata: DiscMetadata, artworkPNG: Data?)
    /// Converts a game the loader can't boot into a format it can. `nil` if no conversion applies.
    func convertedFileName(for url: URL, metadata: DiscMetadata) -> String?
    func convert(_ url: URL, to destination: URL, progress: @escaping (Double) -> Void,
                 isCancelled: @escaping () -> Bool) throws
}

/// How files get onto the card.
protocol StorageBackend: Sendable {
    var name: String { get }
    /// File systems this backend can manage (statfs type names).
    var supportedFileSystems: Set<String> { get }
    func copy(from source: URL, to destination: URL, progress: ((Int64) -> Void)?, isCancelled: @escaping () -> Bool) throws
}

/// A FAT/exFAT card written one file at a time with contiguous preallocation.
struct FATStorageBackend: StorageBackend {
    var name: String { "FAT/exFAT" }
    var supportedFileSystems: Set<String> { ["msdos", "exfat"] }
    func copy(from source: URL, to destination: URL, progress: ((Int64) -> Void)?, isCancelled: @escaping () -> Bool) throws {
        try ContiguousCopier.copy(from: source, to: destination, progress: progress, isCancelled: isCancelled)
    }
}

// MARK: - Loader components

/// The installed state of a component on a card.
struct ComponentStatus: Hashable, Sendable {
    var isInstalled: Bool
    var versionLabel: String          // "r2073", "2026-11-27"
    /// Monotonic version used to compare with releases; nil if unknown.
    var comparableVersion: Int?
    var detail: String = ""
    /// Option values detected on the card, used as install defaults (e.g. boot method).
    var detectedOptions: [String: String] = [:]
    /// Shown instead of "Detected on this card" for options whose detected value is a guess.
    var detectionNotes: [String: String] = [:]
}

/// A release that can be installed.
struct ComponentRelease: Hashable, Sendable {
    var versionLabel: String
    var comparableVersion: Int
    var date: Date?
    var notesURL: URL?
}

/// A choice offered before installing a component (boot method, variant, …).
struct ComponentOption: Identifiable, Hashable, Sendable {
    struct Choice: Identifiable, Hashable, Sendable {
        var id: String
        var title: String
        var detail: String = ""
    }
    var id: String
    var title: String
    var choices: [Choice]
    var defaultChoice: String
}

protocol LoaderComponent: Sendable {
    var id: String { get }
    var name: String { get }              // "Swiss", "Game Boy Interface"
    var shortName: String { get }         // "Swiss", "GBI"
    var symbol: String { get }
    /// Whether the card is "empty" without this component (Swiss: yes, GBI: optional add-on).
    var isPrimary: Bool { get }
    var installOptions: [ComponentOption] { get }
    /// What an in-place update leaves alone, shown in the update sheet.
    var preservedDataDescription: String { get }

    func detect(on volume: URL) async -> ComponentStatus
    func latestRelease(forceRefresh: Bool) async throws -> ComponentRelease?
    /// Installs or updates in place. Must leave user data (settings, saves) untouched.
    func install(_ release: ComponentRelease, on volume: URL, options: [String: String],
                 current: ComponentStatus?, log: @escaping @Sendable (String) -> Void,
                 progress: @escaping @Sendable (Double) -> Void) async throws
}

extension LoaderComponent {
    var preservedDataDescription: String { "Your settings on the card are kept." }

    func updateAvailable(status: ComponentStatus?, latest: ComponentRelease?) -> Bool {
        guard let status, status.isInstalled, let latest else { return false }
        guard let v = status.comparableVersion else { return true }
        return v < latest.comparableVersion
    }
}

// MARK: - Settings files

/// A settings file and the option schema used by the editor.
struct ConfigSpec: Sendable {
    /// Path relative to the card root. For per-game configs, `{id}` is replaced by `configID`.
    var relativePathTemplate: String
    var groups: [SwissOptionGroup]
    /// Per-game files only store values that differ from the global defaults.
    var storesOverridesOnly: Bool
    /// Keys the loader maintains itself and the editor should not show.
    var hiddenKeys: Set<String> = []
    /// Creates a new empty document.
    var makeNew: @Sendable (_ id: String, _ name: String) -> SwissINI

    func relativePath(for id: String = "") -> String {
        relativePathTemplate.replacingOccurrences(of: "{id}", with: id)
    }
}

enum Platforms {
    /// The active platform. A future build could let the user pick, or detect per card.
    static let current: any ConsolePlatform = GameCubePlatform()
}

extension SwissOptionGroup: @unchecked Sendable {}

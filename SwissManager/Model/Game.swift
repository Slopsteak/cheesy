import Foundation

/// One disc image file in a library or on a card.
struct Game: Identifiable, Hashable, Sendable {
    var url: URL
    var relativePath: String      // relative to the collection's games folder
    var fileSize: UInt64
    var modified: Date
    var metadata: DiscMetadata?
    var bannerFile: URL?
    var error: String?
    /// A converted, Swiss-ready copy kept in the library's internal folder.
    var convertedURL: URL?

    var id: String { url.path }

    var title: String {
        metadata?.displayTitle ?? url.deletingPathExtension().lastPathComponent
    }

    var fileName: String { url.lastPathComponent }

    var format: DiscFormat { metadata?.format ?? .unknown }

    /// The file that should be copied to a card.
    var installSource: URL { convertedURL ?? url }

    /// Converted before it goes to a card: Swiss can't boot the format, or it is a full ISO
    /// that NKit shrinks (when converting to NKit is on).
    var needsConversion: Bool {
        guard let m = metadata else { return false }
        return !m.format.isSwissBootable || (DiscConverter.prefersNKit && m.shrinksAsNKit)
    }

    /// Whether this app can make the converted copy.
    var canConvert: Bool {
        guard let m = metadata else { return false }
        return m.format.isConvertible || (DiscConverter.prefersNKit && m.canStoreAsNKit && m.format != .tgc)
    }

    /// File name of the converted copy (kept in the library's internal folder).
    var convertedFileName: String { DiscConverter.isoName(for: url, isNKit: metadata?.convertsToNKit ?? false) }

    /// The other name a converted copy may have, made before the ISO/NKit setting changed.
    var alternateConvertedFileName: String? {
        guard let m = metadata, m.canStoreAsNKit else { return nil }
        return DiscConverter.isoName(for: url, isNKit: !m.convertsToNKit)
    }

    /// The converted copy exists but isn't NKit, while NKit is preferred.
    var canReconvertToNKit: Bool {
        guard let c = convertedURL, let m = metadata else { return false }
        return DiscConverter.prefersNKit && m.canStoreAsNKit && !c.lastPathComponent.lowercased().hasSuffix(".nkit.iso")
    }

    /// Bytes this game takes on a card once converted (if it needs converting).
    var installSizeEstimate: UInt64 {
        if needsConversion && convertedURL == nil { return metadata?.convertedSizeEstimate ?? fileSize }
        return installSource.fileSize
    }

    /// Name the file should have on the card.
    var installFileName: String {
        convertedURL?.lastPathComponent ?? fileName
    }

    /// Relative path on the card (keeps the library's folder structure).
    var installRelativePath: String {
        let dir = (relativePath as NSString).deletingLastPathComponent
        return dir.isEmpty ? installFileName : "\(dir)/\(installFileName)"
    }

    /// Identity used to match the same game across a library and a card.
    var matchKey: String {
        if let m = metadata { return "\(m.gameID)-\(m.discNumber)-\(m.version)" }
        return fileName.lowercased()
    }
}

enum ByteFormat {
    static func string(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

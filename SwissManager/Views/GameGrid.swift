import SwiftUI
import AppKit

/// Small in-memory cache so banners aren't decoded on every redraw.
@MainActor
enum BannerCache {
    private static let cache = NSCache<NSURL, NSImage>()
    static func image(_ url: URL?) -> NSImage? {
        guard let url else { return nil }
        if let img = cache.object(forKey: url as NSURL) { return img }
        guard let img = NSImage(contentsOf: url) else { return nil }
        cache.setObject(img, forKey: url as NSURL)
        return img
    }
}

enum GameSort: String, CaseIterable, Identifiable {
    case title = "Title", size = "Size", gameID = "Game ID", added = "Date Modified"
    var id: String { rawValue }
}

/// Grid of glass game tiles with Finder-style selection.
struct GameGrid<Menu: View>: View {
    let games: [Game]
    @Binding var selection: Set<String>
    var installedKeys: Set<String> = []
    var onOpen: (Game) -> Void
    @ViewBuilder var contextMenu: (Set<String>) -> Menu

    @State private var anchor: String?

    private let columns = [GridItem(.adaptive(minimum: 230, maximum: 320), spacing: 14)]

    var body: some View {
        ScrollView {
            GlassEffectContainer(spacing: 14) {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(games) { game in
                        GameCard(game: game, isSelected: selection.contains(game.id),
                                 isInstalled: installedKeys.contains(game.matchKey))
                            .contentShape(.rect(cornerRadius: 18))
                            .onTapGesture(count: 2) { onOpen(game) }
                            .onTapGesture { select(game) }
                            .contextMenu {
                                contextMenu(selection.contains(game.id) ? selection : [game.id])
                            }
                    }
                }
                .padding(16)
            }
        }
        .background {
            // Clicking empty space clears the selection, like Finder.
            Color.clear.contentShape(.rect).onTapGesture { selection.removeAll() }
        }
    }

    private func select(_ game: Game) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if selection.contains(game.id) { selection.remove(game.id) } else { selection.insert(game.id) }
            anchor = game.id
        } else if mods.contains(.shift), let a = anchor,
                  let i = games.firstIndex(where: { $0.id == a }), let j = games.firstIndex(where: { $0.id == game.id }) {
            selection = Set(games[min(i, j)...max(i, j)].map(\.id))
        } else {
            selection = [game.id]
            anchor = game.id
        }
    }
}

struct GameCard: View {
    let game: Game
    var isSelected: Bool
    var isInstalled: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            banner
            Text(game.title)
                .font(.headline)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            HStack(spacing: 6) {
                badges
                Spacer(minLength: 4)
                Text(ByteFormat.string(game.fileSize))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .glassEffect(isSelected ? .regular.tint(.accentColor.opacity(0.35)).interactive() : .regular.interactive(),
                     in: .rect(cornerRadius: 18))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 2)
            }
        }
        .help(game.fileName)
    }

    @ViewBuilder private var banner: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.25))
            if let img = BannerCache.image(game.bannerFile) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(3, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 10))
            } else if game.metadata == nil && game.error == nil {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "opticaldisc").font(.title).foregroundStyle(.secondary)
            }
        }
        .aspectRatio(3, contentMode: .fit)
        .overlay(alignment: .topTrailing) {
            if isInstalled {
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .green)
                    .shadow(color: .black.opacity(0.6), radius: 1.5) // stays visible on light banners
                    .padding(5)
                    .help("On the selected card")
            }
        }
    }

    @ViewBuilder private var badges: some View {
        if let m = game.metadata {
            if m.discNumber > 0 || game.fileName.lowercased().contains("disc 1") || game.fileName.lowercased().contains("disk 1") {
                Badge(text: "Disc \(m.discNumber + 1)")
            }
            if m.format != .iso { Badge(text: m.format.displayName, tint: m.format.isSwissBootable ? nil : .orange) }
            if let c = game.convertedURL {
                Badge(text: c.lastPathComponent.lowercased().hasSuffix(".nkit.iso") ? "NKit ready" : "ISO ready", tint: .green)
            }
            if m.swissPlayabilityWarning != nil && game.convertedURL == nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help(m.swissPlayabilityWarning ?? "")
            }
        } else if let e = game.error {
            Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red).help(e)
        }
    }
}

struct Badge: View {
    var text: String
    var tint: Color? = nil

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(tint ?? .secondary)
            .background((tint ?? .secondary).opacity(0.15), in: .capsule)
    }
}

extension Array where Element == Game {
    func filtered(_ query: String, sort: GameSort) -> [Game] {
        var list = self
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(q) || $0.fileName.localizedCaseInsensitiveContains(q)
                    || ($0.metadata?.gameID.localizedCaseInsensitiveContains(q) ?? false)
            }
        }
        switch sort {
        case .title: list.sort { ($0.title, $0.metadata?.discNumber ?? 0) < ($1.title, $1.metadata?.discNumber ?? 0) }
        case .size: list.sort { $0.fileSize > $1.fileSize }
        case .gameID: list.sort { ($0.metadata?.gameID ?? "~") < ($1.metadata?.gameID ?? "~") }
        case .added: list.sort { $0.modified > $1.modified }
        }
        return list
    }
}

/// Large header shared by the library and drive views.
struct CollectionHeader<Trailing: View>: View {
    var symbol: String
    var title: String
    var subtitle: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
                .glassEffect(.regular, in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.largeTitle.weight(.semibold)).lineLimit(1)
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }
}

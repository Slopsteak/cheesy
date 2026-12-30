import SwiftUI
import AppKit

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    let library: LibraryModel
    @State private var selection: Set<String> = []
    @State private var query = ""
    @State private var sort: GameSort = .title
    @State private var detailGame: Game?
    @State private var installExpanded = false
    @State private var compareDriveID: String?
    /// Read so the view redraws when the ISO/NKit setting changes.
    @AppStorage(DiscConverter.preferNKitKey) private var prefersNKit = true

    private var games: [Game] { library.collection.games.filtered(query, sort: sort) }
    private var selectedGames: [Game] { library.collection.games.filter { selection.contains($0.id) } }

    private var installedKeys: Set<String> {
        guard let id = compareDriveID, let d = model.drive(id) else { return [] }
        return Set(d.collection.games.map(\.matchKey))
    }

    var body: some View {
        VStack(spacing: 0) {
            CollectionHeader(symbol: library.library.symbol, title: library.library.name, subtitle: subtitle) {
                SyncButton(library: library, games: selection.isEmpty ? library.collection.games : selectedGames,
                           selectionCount: selection.count, expanded: $installExpanded)
            }
            .zIndex(1)
            content
                // Click outside the open Sync panel to close it. This only covers the area below
                // the header: the header (and the panel growing out of it) draws above it via
                // zIndex, so clicks on the panel's own buttons reach them.
                .overlay {
                    if installExpanded {
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(.bouncy) { installExpanded = false } }
                    }
                }
        }
        .onExitCommand { if installExpanded { withAnimation(.bouncy) { installExpanded = false } } }
        .navigationTitle(library.library.name)
        .searchable(text: $query, placement: .toolbar, prompt: "Search games")
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Sort By", selection: $sort) {
                        ForEach(GameSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    if !model.drives.isEmpty {
                        Picker("Show Games On", selection: $compareDriveID) {
                            Text("None").tag(String?.none)
                            ForEach(model.drives) { Text($0.info.name).tag(Optional($0.id)) }
                        }
                    }
                } label: {
                    Label("View Options", systemImage: "line.3.horizontal.decrease")
                }
            }
            ToolbarItem {
                Button { library.refresh() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            }
        }
        .sheet(item: $detailGame) { game in
            GameDetailView(game: game, context: .library(library))
        }
        .onAppear { if compareDriveID == nil { compareDriveID = model.drives.first?.id } }
    }

    /// Notices and the game grid, below the header.
    @ViewBuilder private var content: some View {
        VStack(spacing: 0) {
            if let err = library.collection.error {
                Banner(symbol: "exclamationmark.triangle", text: err, tint: .orange) {
                    Button("Retry") { library.refresh() }
                }
            }
            let pending = library.collection.games.filter { $0.needsConversion && $0.convertedURL == nil && $0.canConvert }
            if !pending.isEmpty {
                Banner(symbol: "arrow.triangle.2.circlepath", text: conversionNotice(pending), tint: .accentColor) {
                    Button("Convert All") { model.convertAll(in: library) }
                }
            }
            if library.collection.games.isEmpty && !library.collection.isScanning && library.collection.error == nil {
                ContentUnavailableView("No Games", systemImage: "opticaldisc",
                                       description: Text("Add ISO, NKit, CISO, GCZ or RVZ files to \(library.library.path)."))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GameGrid(games: games, selection: $selection, installedKeys: installedKeys, onOpen: { detailGame = $0 }) { ids in
                    contextMenu(ids)
                }
            }
        }
    }

    private func conversionNotice(_ pending: [Game]) -> String {
        let unbootable = pending.filter { !$0.format.isSwissBootable }.count
        let shrink = pending.count - unbootable
        let target = DiscConverter.prefersNKit ? "NKit" : "ISO"
        var parts: [String] = []
        if unbootable > 0 {
            parts.append("\(unbootable) game\(unbootable == 1 ? "" : "s") must be converted to \(target) before Swiss can boot \(unbootable == 1 ? "it" : "them").")
        }
        if shrink > 0 {
            let saved = pending.filter { $0.format.isSwissBootable }
                .reduce(UInt64(0)) { $0 + ($1.fileSize - min($1.fileSize, $1.installSizeEstimate)) }
            parts.append("\(shrink) full-size ISO\(shrink == 1 ? "" : "s") can be stored as NKit, saving about \(ByteFormat.string(saved)) on cards.")
        }
        return (parts + ["Originals are kept; converted copies are stored inside the library."]).joined(separator: " ")
    }

    private var subtitle: String {
        let c = library.collection
        var s = "\(c.games.count) game\(c.games.count == 1 ? "" : "s") · \(ByteFormat.string(c.totalSize))"
        if library.library.kind == .smb { s += " · \(library.library.smbURL ?? "SMB")" } else { s += " · \(library.library.path)" }
        if c.pendingReads > 0 { s += " · reading \(c.pendingReads)…" }
        return s
    }

    @ViewBuilder private func contextMenu(_ ids: Set<String>) -> some View {
        let games = library.collection.games.filter { ids.contains($0.id) }
        if games.count == 1, let g = games.first {
            Button("Get Info") { detailGame = g }
        }
        if !model.drives.isEmpty {
            Menu("Copy to Card") {
                ForEach(model.drives) { d in
                    Button(d.info.name) { model.install(games: games, from: library, to: d) }
                }
            }
        }
        let convertible = games.filter { ($0.needsConversion && $0.convertedURL == nil && $0.canConvert) || $0.canReconvertToNKit }
        if !convertible.isEmpty {
            Button(convertible.allSatisfy({ $0.metadata?.convertsToNKit == true }) ? "Convert to NKit" : "Convert") {
                for g in convertible { model.convert(g, in: library) }
            }
        }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(games.map(\.url)) }
    }
}

/// "Sync to…" glass button that morphs into a panel listing the cards to sync with.
struct SyncButton: View {
    @Environment(AppModel.self) private var model
    let library: LibraryModel
    let games: [Game]
    let selectionCount: Int
    @Binding var expanded: Bool
    @AppStorage("syncCardGamesToLibrary") private var importFromCard = true
    @Namespace private var glass

    /// Copying card games into the library only applies when syncing the whole library.
    private var importing: Bool { importFromCard && selectionCount == 0 }

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            if expanded {
                panel
                    .glassEffect(.regular, in: .rect(cornerRadius: 20))
                    .glassEffectID("sync", in: glass)
            } else {
                Button {
                    withAnimation(.bouncy) { expanded = true }
                } label: {
                    Label(selectionCount > 0 ? "Sync \(selectionCount) to…" : "Sync to…", systemImage: "arrow.triangle.2.circlepath")
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .glassEffectID("sync", in: glass)
                .disabled(library.collection.games.isEmpty && model.drives.isEmpty)
            }
        }
        .frame(width: expanded ? 360 : nil, height: 44, alignment: .topTrailing)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(selectionCount > 0 ? "Sync \(selectionCount) selected" : "Sync \(library.library.name)")
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button {
                    withAnimation(.bouncy) { expanded = false }
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
            }
            if model.drives.isEmpty {
                Text("Insert an SD card to sync games.")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }
            ForEach(model.drives) { drive in
                DriveSyncRow(drive: drive, library: library, games: games, importing: importing) {
                    model.sync(games: games, from: library, to: drive, importFromCard: importing)
                    withAnimation(.bouncy) { expanded = false }
                }
            }
            if selectionCount == 0 {
                Toggle("Copy games from the card that aren\u{2019}t in this library", isOn: $importFromCard)
                    .toggleStyle(.checkbox)
                    .font(.callout)
            }
            Text("Games that match on both sides are skipped. If the card has a different version of a game, the library\u{2019}s version replaces it. Games in your library are never replaced. Swiss game settings are synced both ways.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 360, alignment: .leading)
    }
}

private struct DriveSyncRow: View {
    let drive: DriveModel
    let library: LibraryModel
    let games: [Game]
    let importing: Bool
    var action: () -> Void
    @AppStorage(DiscConverter.preferNKitKey) private var prefersNKit = true

    var body: some View {
        let onCard = Set(drive.collection.games.map(\.matchKey))
        let missing = games.filter { !onCard.contains($0.matchKey) }
        let bytes = missing.reduce(UInt64(0)) { $0 + $1.installSizeEstimate }
        // Games the card has as full ISOs that this sync replaces with NKit copies.
        let cardByKey = Dictionary(drive.collection.games.map { ($0.matchKey, $0) }, uniquingKeysWith: { a, _ in a })
        let shrink = games.filter { g in
            guard let card = cardByKey[g.matchKey], let cm = card.metadata, !cm.isNKit, cm.canStoreAsNKit else { return false }
            if let c = g.convertedURL { return c.lastPathComponent.lowercased().hasSuffix(".nkit.iso") }
            return g.needsConversion && g.metadata?.convertsToNKit == true
        }
        let shrinkSaves = shrink.reduce(UInt64(0)) { total, g in
            let cardSize = cardByKey[g.matchKey]?.fileSize ?? 0
            return total + (cardSize > g.installSizeEstimate ? cardSize - g.installSizeEstimate : 0)
        }
        let imports = importing ? GameInstaller.importPlan(from: drive, to: library) : []
        let importBytes = imports.reduce(UInt64(0)) { $0 + $1.game.fileSize }
        let libraryFree = library.library.url.availableCapacity
        let cardTooSmall = bytes > drive.info.available
        let libraryTooSmall = libraryFree > 0 && importBytes > libraryFree
        let loading = drive.collection.isScanning || drive.collection.pendingReads > 0
            || library.collection.isScanning || library.collection.pendingReads > 0
        HStack(spacing: 10) {
            Image(systemName: "sdcard.fill").font(.title2).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(drive.info.name).font(.body.weight(.medium))
                if loading {
                    Text("Reading games…").font(.caption).foregroundStyle(.secondary)
                } else if missing.isEmpty && imports.isEmpty && shrink.isEmpty {
                    Text("Up to date · \(ByteFormat.string(drive.info.available)) free")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    if !missing.isEmpty {
                        Label("\(missing.count) to card · \(ByteFormat.string(bytes)) of \(ByteFormat.string(drive.info.available)) free",
                              systemImage: "arrow.down")
                            .font(.caption)
                            .foregroundStyle(cardTooSmall ? .red : .secondary)
                    }
                    if !shrink.isEmpty {
                        Label("\(shrink.count) to shrink as NKit · saves \(ByteFormat.string(shrinkSaves))",
                              systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !imports.isEmpty {
                        Label("\(imports.count) to library · \(ByteFormat.string(importBytes))", systemImage: "arrow.up")
                            .font(.caption)
                            .foregroundStyle(libraryTooSmall ? .red : .secondary)
                    }
                }
            }
            Spacer()
            Button("Sync", action: action)
                .buttonStyle(.glassProminent)
                .disabled(loading || !drive.hasLoader || cardTooSmall || libraryTooSmall)
                .help(cardTooSmall ? "Not enough free space on \(drive.info.name). Select fewer games."
                      : libraryTooSmall ? "Not enough free space for \(library.library.name)."
                      : !drive.hasLoader ? "Install Swiss on \(drive.info.name) first." : "")
        }
        .padding(8)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
    }
}

/// Inline notice strip under the header.
struct Banner<Actions: View>: View {
    var symbol: String
    var text: String
    var tint: Color
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            // A bounded line limit (not fixedSize) keeps the minimum height sane when the
            // split view measures this view at a tiny width.
            Text(text).font(.callout).lineLimit(1...3)
                .frame(maxWidth: .infinity, alignment: .leading)
            actions.buttonStyle(.glass)
        }
        .padding(10)
        .glassEffect(.regular.tint(tint.opacity(0.12)), in: .rect(cornerRadius: 14))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }
}

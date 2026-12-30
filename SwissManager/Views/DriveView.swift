import SwiftUI
import AppKit

struct DriveView: View {
    @Environment(AppModel.self) private var model
    let drive: DriveModel
    @State private var selection: Set<String> = []
    @State private var query = ""
    @State private var sort: GameSort = .title
    @State private var detailGame: Game?
    @State private var installComponent: ComponentSheetItem?
    @State private var showGlobalConfig = false
    @State private var showFormat = false
    @State private var showHealth = false
    @State private var confirmDelete: [Game] = []

    private var games: [Game] { drive.collection.games.filtered(query, sort: sort) }

    var body: some View {
        VStack(spacing: 0) {
            CollectionHeader(symbol: drive.hasLoader ? "sdcard.fill" : "sdcard", title: drive.info.name, subtitle: subtitle) {
                ComponentBadges(drive: drive) { component in
                    installComponent = ComponentSheetItem(component: component)
                }
            }
            CapacityBar(drive: drive)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            notices
            if drive.collection.games.isEmpty && !drive.collection.isScanning {
                ContentUnavailableView {
                    Label("No Games on \(drive.info.name)", systemImage: "opticaldisc")
                } description: {
                    Text("Select a library and use Sync to… to copy games to this card.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GameGrid(games: games, selection: $selection, onOpen: { detailGame = $0 }) { ids in
                    contextMenu(ids)
                }
            }
        }
        .navigationTitle(drive.info.name)
        .searchable(text: $query, placement: .toolbar, prompt: "Search games")
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Sort By", selection: $sort) {
                        ForEach(GameSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: { Label("Sort", systemImage: "line.3.horizontal.decrease") }
            }
            ToolbarItem {
                Menu {
                    if drive.platform.globalConfig != nil {
                        Button("\(drive.platform.loaderName) Settings…", systemImage: "slider.horizontal.3") { showGlobalConfig = true }
                            .disabled(!drive.hasLoader)
                    }
                    Button("Card Health…", systemImage: "stethoscope") { showHealth = true }
                    Button("Remove macOS Metadata", systemImage: "trash.slash") { model.cleanMacMetadata(drive) }
                    Divider()
                    Button("Format Card…", systemImage: "sdcard") { showFormat = true }
                    Divider()
                    Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([drive.url]) }
                    Button("Clean & Unmount", systemImage: "eject") { model.unmount(drive) }
                } label: {
                    Label("Card Actions", systemImage: "ellipsis.circle")
                }
            }
            ToolbarItem {
                Button { drive.collection.scan(); drive.refreshInfo() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            }
        }
        .sheet(item: $detailGame) { game in
            GameDetailView(game: game, context: .drive(drive))
        }
        .sheet(item: $installComponent) { item in
            InstallComponentSheet(component: item.component, drive: drive)
        }
        .sheet(isPresented: $showGlobalConfig) {
            if let spec = drive.platform.globalConfig, let url = drive.globalConfigURL {
                ConfigEditorSheet(title: "\(drive.platform.loaderName) Settings", subtitle: drive.info.name,
                                  url: url, spec: spec, configID: "", gameName: "")
            }
        }
        .focusedSceneValue(\.cardCommands, CardCommandTarget(
            name: drive.info.name,
            loaderName: drive.platform.loaderName,
            canEditSettings: drive.platform.globalConfig != nil && drive.hasLoader,
            settings: { showGlobalConfig = true },
            health: { showHealth = true },
            cleanMetadata: { model.cleanMacMetadata(drive) },
            format: { showFormat = true },
            showInFinder: { NSWorkspace.shared.activateFileViewerSelecting([drive.url]) },
            unmount: { model.unmount(drive) }))
        .sheet(isPresented: $showFormat) { FormatSheet(drive: drive) }
        .sheet(isPresented: $showHealth) { CardHealthSheet(drive: drive) }
        .confirmationDialog("Delete \(confirmDelete.count) game\(confirmDelete.count == 1 ? "" : "s") from \(drive.info.name)?",
                            isPresented: Binding(get: { !confirmDelete.isEmpty }, set: { if !$0 { confirmDelete = [] } })) {
            Button("Delete", role: .destructive) {
                model.deleteFromDrive(confirmDelete, drive: drive)
                selection.subtract(confirmDelete.map(\.id))
                confirmDelete = []
            }
        } message: {
            Text("The files are removed from the card. Copies in your libraries are not affected.")
        }
    }

    private var subtitle: String {
        let c = drive.collection
        var s = "\(c.games.count) game\(c.games.count == 1 ? "" : "s") · \(drive.info.fileSystemLabel) · \(drive.info.allocationBlockSize / 1024) KiB clusters"
        if c.pendingReads > 0 { s += " · reading \(c.pendingReads)…" }
        return s
    }

    @ViewBuilder private var notices: some View {
        if !drive.info.isSwissCompatible {
            Banner(symbol: "exclamationmark.triangle", text: "\(drive.platform.loaderName) can't read \(drive.info.fileSystemLabel) volumes. Format the card as FAT32.", tint: .red) {
                Button("Format…") { showFormat = true }
            }
        } else if drive.components.isEmpty == false && !drive.hasLoader {
            Banner(symbol: "sdcard", text: "\(drive.platform.loaderName) isn't installed on this card yet.", tint: .accentColor) {
                if let primary = drive.platform.components.first(where: \.isPrimary) {
                    Button("Install \(primary.shortName)…") { installComponent = ComponentSheetItem(component: primary) }
                }
            }
        }
        if let report = drive.fragmentation, !report.fragmentedFiles.isEmpty {
            let unbootable = report.unbootableFiles.count
            Banner(symbol: unbootable > 0 ? "exclamationmark.octagon" : "square.stack.3d.down.right",
                   text: unbootable > 0
                   ? "\(unbootable) file\(unbootable == 1 ? " is" : "s are") too fragmented for \(drive.platform.loaderName) to boot."
                   : "\(report.fragmentedFiles.count) file\(report.fragmentedFiles.count == 1 ? " is" : "s are") fragmented.",
                   tint: unbootable > 0 ? .red : .orange) {
                Button("Details…") { showHealth = true }
            }
        }
        if let err = model.releaseError {
            Banner(symbol: "wifi.exclamationmark", text: err, tint: .secondary) {
                Button("Retry") { Task { await model.refreshReleases(force: true) } }
            }
        }
    }

    @ViewBuilder private func contextMenu(_ ids: Set<String>) -> some View {
        let games = drive.collection.games.filter { ids.contains($0.id) }
        if games.count == 1, let g = games.first {
            Button("Get Info") { detailGame = g }
        }
        if !model.libraries.isEmpty {
            Menu("Copy to Library") {
                ForEach(model.libraries) { lib in
                    Button(lib.library.name) { model.copyToLibrary(games, from: drive, to: lib) }
                }
            }
        }
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(games.map(\.url)) }
        Divider()
        Button("Delete from Card…", role: .destructive) { confirmDelete = games }
    }
}

struct ComponentSheetItem: Identifiable {
    let component: any LoaderComponent
    var id: String { component.id }
}

/// Version capsules for each loader component, with an Update button when a newer release exists.
struct ComponentBadges: View {
    @Environment(AppModel.self) private var model
    let drive: DriveModel
    var onInstall: (any LoaderComponent) -> Void

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(drive.platform.components, id: \.id) { component in
                    let status = drive.components[component.id]
                    if status?.isInstalled == true || component.isPrimary {
                        badge(component, status)
                    }
                }
                let optional = drive.platform.components.filter { !$0.isPrimary && drive.components[$0.id]?.isInstalled != true }
                if drive.hasLoader, !optional.isEmpty {
                    Menu {
                        ForEach(optional, id: \.id) { c in
                            Button("Install \(c.name)…", systemImage: c.symbol) { onInstall(c) }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .menuIndicator(.hidden)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .help("Add a component")
                }
            }
        }
    }

    @ViewBuilder private func badge(_ component: any LoaderComponent, _ status: ComponentStatus?) -> some View {
        let update = model.updateAvailable(component, on: drive)
        let latest = model.latestReleases[component.id]
        HStack(spacing: 8) {
            Image(systemName: component.symbol).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 0) {
                Text(component.shortName).font(.caption).foregroundStyle(.secondary)
                Text(status?.versionLabel ?? "…").font(.callout.weight(.semibold).monospacedDigit())
            }
            if update, let latest {
                Button("Update to \(latest.versionLabel)") { onInstall(component) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
            } else if status?.isInstalled == false {
                Button("Install…") { onInstall(component) }
                    .buttonStyle(.glassProminent)
                    .controlSize(.small)
            } else if status != nil, latest != nil {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).help("Up to date")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, update || status?.isInstalled == false ? 6 : 12)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .capsule)
        .help(status?.detail ?? "")
        .contextMenu {
            Button("Reinstall \(component.shortName)…") { onInstall(component) }
                .disabled(latest == nil)
            if let url = latest?.notesURL {
                Button("Release Notes") { NSWorkspace.shared.open(url) }
            }
        }
    }
}

struct CapacityBar: View {
    let drive: DriveModel

    var body: some View {
        let total = Double(max(drive.info.capacity, 1))
        let games = Double(drive.collection.totalSize)
        let used = Double(drive.info.used)
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(Color.secondary.opacity(0.5))
                        .frame(width: geo.size.width * min(used / total, 1))
                    Capsule().fill(Color.accentColor.gradient)
                        .frame(width: geo.size.width * min(games / total, 1))
                }
            }
            .frame(height: 8)
            HStack(spacing: 12) {
                Label("Games \(ByteFormat.string(drive.collection.totalSize))", systemImage: "circle.fill")
                    .foregroundStyle(Color.accentColor)
                Label("Other \(ByteFormat.string(drive.info.used > drive.collection.totalSize ? drive.info.used - drive.collection.totalSize : 0))", systemImage: "circle.fill")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(ByteFormat.string(drive.info.available)) free of \(ByteFormat.string(drive.info.capacity))")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .labelStyle(CompactDotLabel())
        }
    }
}

private struct CompactDotLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 6))
            configuration.title.foregroundStyle(.secondary)
        }
    }
}

/// Install/update a loader component, choosing options such as the boot method.
struct InstallComponentSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let component: any LoaderComponent
    let drive: DriveModel
    /// Only what the user picked here; anything else follows what's detected on the card.
    @State private var options: [String: String] = [:]

    var body: some View {
        let status = drive.components[component.id]
        let latest = model.latestReleases[component.id]
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: component.symbol).font(.largeTitle).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading) {
                    Text(status?.isInstalled == true ? "Update \(component.name)" : "Install \(component.name)").font(.title2.bold())
                    Text("on \(drive.info.name)").foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Installed").foregroundStyle(.secondary)
                    Text(status?.versionLabel ?? "—")
                }
                GridRow {
                    Text("Latest").foregroundStyle(.secondary)
                    Text(latest?.versionLabel ?? "Unavailable")
                }
                if let d = status?.detail, !d.isEmpty {
                    GridRow {
                        Text("Files").foregroundStyle(.secondary)
                        Text(d).font(.caption).lineLimit(3)
                    }
                }
            }
            ForEach(component.installOptions) { opt in
                VStack(alignment: .leading, spacing: 6) {
                    Text(opt.title).font(.headline)
                    Picker(opt.title, selection: Binding(get: { choice(for: opt) },
                                                         set: { options[opt.id] = $0 })) {
                        ForEach(opt.choices) { c in Text(c.title).tag(c.id) }
                    }
                    .labelsHidden()
                    if let c = opt.choices.first(where: { $0.id == choice(for: opt) }), !c.detail.isEmpty {
                        Text(c.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let note = status?.detectionNotes[opt.id] {
                        Label(note, systemImage: "questionmark.circle")
                            .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    } else if let d = opt.choices.first(where: { $0.id == status?.detectedOptions[opt.id] }) {
                        let matches = d.id == choice(for: opt)
                        Label("Detected on this card: \(d.title)", systemImage: matches ? "checkmark.circle" : "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(matches ? Color.secondary : Color.orange)
                    }
                }
            }
            Text("Files are updated in place. \(component.preservedDataDescription)")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                if let url = latest?.notesURL {
                    Link("Release Notes", destination: url)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button(status?.isInstalled == true ? "Update" : "Install") {
                    model.install(component, on: drive, options: resolvedOptions)
                    dismiss()
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(latest == nil)
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private func choice(for opt: ComponentOption) -> String {
        options[opt.id] ?? drive.components[component.id]?.detectedOptions[opt.id] ?? opt.defaultChoice
    }

    private var resolvedOptions: [String: String] {
        var o: [String: String] = [:]
        for opt in component.installOptions { o[opt.id] = choice(for: opt) }
        return o
    }
}

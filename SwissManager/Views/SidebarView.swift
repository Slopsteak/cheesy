import SwiftUI
import AppKit

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @State private var renaming: LibraryModel?
    @State private var renameText = ""

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section {
                ForEach(model.libraries) { lib in
                    LibraryRow(library: lib)
                        .tag(SidebarItem.library(lib.id))
                        .contextMenu {
                            Button("Rename…") { renameText = lib.library.name; renaming = lib }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([lib.library.url]) }
                                .disabled(!lib.library.isReachable)
                            Button("Refresh") { lib.refresh() }
                            Divider()
                            Button("Remove Library", role: .destructive) { model.removeLibrary(lib.id) }
                        }
                }
            } header: {
                SidebarHeader(title: "Library") {
                    Menu {
                        Button("Local Folder…", systemImage: "folder") { model.addLibraryKind = .local }
                        Button("SMB Share…", systemImage: "server.rack") { model.addLibraryKind = .smb }
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .help("Add a library")
                }
            }

            Section {
                ForEach(model.drives) { drive in
                    DriveRow(drive: drive)
                        .tag(SidebarItem.drive(drive.id))
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([drive.url]) }
                            Button("Refresh") { drive.collection.scan(); drive.refreshInfo() }
                            Divider()
                            Button("Clean & Unmount", systemImage: "eject") { model.unmount(drive) }
                            if drive.info.isManuallyAdded {
                                Button("Remove from Sidebar") { model.forgetDrive(drive) }
                            }
                        }
                }
                if model.drives.isEmpty {
                    Text("Insert an SD card")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                }
            } header: {
                SidebarHeader(title: "Swiss") {
                    Button {
                        model.chooseDriveToAdd()
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                    .buttonStyle(.plain)
                    .help("Add a drive or folder that holds a Swiss install")
                }
            }
        }
        .listStyle(.sidebar)
        .sheet(item: $model.addLibraryKind) { kind in
            AddLibrarySheet(kind: kind)
        }
        .alert("Rename Library", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") { if let r = renaming { model.renameLibrary(r.id, to: renameText) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }
}

extension Library.Kind: Identifiable { var id: String { rawValue } }

private struct SidebarHeader<Accessory: View>: View {
    var title: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            accessory
                .foregroundStyle(.secondary)
        }
    }
}

private struct LibraryRow: View {
    let library: LibraryModel

    var body: some View {
        Label {
            HStack {
                Text(library.library.name).lineLimit(1)
                Spacer()
                if library.collection.isScanning || library.isMounting {
                    ProgressView().controlSize(.mini)
                } else if !library.library.isReachable {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                        .help("Not available")
                }
            }
        } icon: {
            Image(systemName: library.library.symbol)
        }
    }
}

private struct DriveRow: View {
    @Environment(AppModel.self) private var model
    /// `.increased` on the selected (accent-filled) row, where an accent-colored badge would vanish.
    @Environment(\.backgroundProminence) private var prominence
    let drive: DriveModel

    var body: some View {
        Label {
            HStack(spacing: 6) {
                Text(drive.info.name).lineLimit(1)
                Spacer(minLength: 4)
                if drive.collection.isScanning {
                    ProgressView().controlSize(.mini)
                }
                if model.anyUpdateAvailable(drive) {
                    Image(systemName: "arrow.up.circle.fill")
                        .foregroundStyle(prominence == .increased ? Color.white : Color.accentColor)
                        .help("Update available")
                }
                Button {
                    model.unmount(drive)
                } label: {
                    Image(systemName: "eject")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Remove macOS metadata files and unmount")
            }
        } icon: {
            Image(systemName: drive.hasLoader ? "sdcard.fill" : "sdcard")
        }
    }
}

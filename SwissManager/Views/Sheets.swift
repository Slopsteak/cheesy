import SwiftUI
import AppKit

// MARK: - Format

struct FormatSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let drive: DriveModel
    @State private var options = SDFormatter.Options()
    @State private var keepFiles = true
    @State private var confirmText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "sdcard").font(.largeTitle).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading) {
                    Text("Format \(drive.info.name)").font(.title2.bold())
                    Text("\(ByteFormat.string(drive.info.capacity)) · currently \(drive.info.fileSystemLabel), \(drive.info.allocationBlockSize / 1024) KiB clusters")
                        .foregroundStyle(.secondary)
                }
            }
            Form {
                TextField("Name", text: $options.name)
                Picker("File System", selection: $options.fileSystem) {
                    ForEach(SDFormatter.FileSystem.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Cluster Size", selection: $options.clusterSize) {
                    ForEach(clusterChoices, id: \.self) { size in
                        Text("\(size / 1024) KiB\(size == SDFormatter.recommendedClusterSize(capacity: drive.info.capacity) ? " (recommended)" : "")").tag(size)
                    }
                }
                Toggle("Align to 4 MiB erase blocks", isOn: $options.alignData)
                    .disabled(options.fileSystem != .fat32)
                Toggle("Keep my files (back up, format, restore)", isOn: $keepFiles)
            }
            .formStyle(.grouped)
            .frame(height: 230)
            Text(keepFiles
                 ? "Everything on the card is copied to your Mac, the card is formatted, and every file is written back one at a time. This also removes all fragmentation. Backups are kept in Application Support/Cheesy/Card Backups."
                 : "Everything on the card will be erased.")
                .font(.callout)
                .foregroundStyle(keepFiles ? Color.secondary : Color.red)
                .fixedSize(horizontal: false, vertical: true)
            if !keepFiles {
                TextField("Type \(drive.info.name) to confirm", text: $confirmText)
            }
            Text("FAT32 with large clusters is the most compatible choice for Swiss. After formatting, Spotlight, Trash and fseventsd are disabled on the card.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button(keepFiles ? "Rebuild Card" : "Erase", role: keepFiles ? nil : .destructive) {
                    if keepFiles { model.rebuildCard(drive, options: options) } else { model.formatCard(drive, options: options) }
                    dismiss()
                }
                .buttonStyle(.glassProminent)
                .disabled(!keepFiles && confirmText != drive.info.name)
            }
        }
        .padding(24)
        .frame(width: 500)
        .onAppear {
            options.name = SDFormatter.sanitizedName(drive.info.name)
            options.clusterSize = SDFormatter.recommendedClusterSize(capacity: drive.info.capacity)
        }
        .onChange(of: options.fileSystem) { _, fs in
            options.clusterSize = fs == .exfat ? 128 * 1024 : SDFormatter.recommendedClusterSize(capacity: drive.info.capacity)
        }
    }

    private var clusterChoices: [Int] {
        options.fileSystem == .exfat ? [32 * 1024, 64 * 1024, 128 * 1024, 256 * 1024] : SDFormatter.clusterChoices
    }
}

// MARK: - Card health

struct CardHealthSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let drive: DriveModel
    @State private var showFormat = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "stethoscope").font(.largeTitle).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading) {
                    Text("Card Health").font(.title2.bold())
                    Text(drive.info.name).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check Now") { model.analyzeFragmentation(drive) }
                    .buttonStyle(.glassProminent)
            }
            if let r = drive.fragmentation {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow { Text("File system").foregroundStyle(.secondary); Text("\(r.fileSystem), \(r.clusterSize / 1024) KiB clusters") }
                    GridRow { Text("Data alignment").foregroundStyle(.secondary)
                        Text(alignmentText(r)) }
                    GridRow { Text("Files").foregroundStyle(.secondary); Text("\(r.files.count), \(r.fragmentedFiles.count) fragmented") }
                    GridRow { Text("Free space").foregroundStyle(.secondary)
                        Text("\(ByteFormat.string(UInt64(r.freeClusters) * UInt64(r.clusterSize))) in \(r.freeRuns) run\(r.freeRuns == 1 ? "" : "s"); largest \(ByteFormat.string(r.largestFreeRunBytes))") }
                    if let d = drive.fragmentationDate {
                        GridRow { Text("Checked").foregroundStyle(.secondary); Text(d.formatted(date: .omitted, time: .shortened)) }
                    }
                }
                if r.fragmentedFiles.isEmpty {
                    Label("No fragmented files. Every game is stored in one piece.", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                } else {
                    Table(r.fragmentedFiles.sorted { $0.fragments > $1.fragments }) {
                        TableColumn("File") { f in Text(f.path).lineLimit(1).truncationMode(.middle) }
                        TableColumn("Size") { f in Text(ByteFormat.string(f.size)) }.width(80)
                        TableColumn("Fragments") { f in
                            Text("\(f.fragments)").foregroundStyle(f.fragments > FragmentationReport.swissFragmentLimit ? .red : .primary)
                        }.width(80)
                    }
                    .frame(minHeight: 160)
                    if r.unbootableFiles.isEmpty {
                        Label("Every file is within Swiss's limit of \(FragmentationReport.swissFragmentLimit) fragments, so all games will load. Rewriting is optional.",
                              systemImage: "checkmark.seal.fill")
                            .font(.callout).foregroundStyle(.green).fixedSize(horizontal: false, vertical: true)
                    } else {
                        Label("\(r.unbootableFiles.count) file\(r.unbootableFiles.count == 1 ? " has" : "s have") more than \(FragmentationReport.swissFragmentLimit) fragments, which Swiss can't load. Rewrite or rebuild to fix \(r.unbootableFiles.count == 1 ? "it" : "them").",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Rewriting moves each file into one free run on the card. Rebuilding copies everything off, formats, and writes it all back in order.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Rewrite Fragmented Files") {
                            model.defragmentFiles(drive, paths: r.fragmentedFiles.map(\.path))
                            dismiss()
                        }
                        .disabled(r.fragmentedFiles.map(\.size).max() ?? 0 > r.largestFreeRunBytes)
                        Button("Rebuild Card…") { showFormat = true }
                    }
                    .buttonStyle(.glass)
                }
            } else {
                Text("Checking reads the card's file allocation table directly to find files split into pieces. Most card readers need your password for this, because the card is read as a raw device.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 600)
        .sheet(isPresented: $showFormat) { FormatSheet(drive: drive) }
    }

    private func alignmentText(_ r: FragmentationReport) -> String {
        let mib = r.dataRegionOffset % (4 << 20) == 0
        return mib ? "Aligned (relative to partition)" : "Data starts at \(r.dataRegionOffset / 1024) KiB"
    }
}

// MARK: - Add library

struct AddLibrarySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let kind: Library.Kind
    @State private var name = ""
    @State private var path = ""
    @State private var smbURL = "smb://"
    @State private var subpath = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(kind == .local ? "Add Local Library" : "Add SMB Library", systemImage: kind == .local ? "folder" : "server.rack")
                .font(.title2.bold())
            Form {
                TextField("Name", text: $name, prompt: Text("GameCube Games"))
                if kind == .local {
                    HStack {
                        TextField("Folder", text: $path, prompt: Text("Choose a folder"))
                        Button("Choose…", action: choose)
                    }
                    Button("Create New Library in Home Folder") {
                        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("GameCube Library")
                        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                        path = url.path
                        if name.isEmpty { name = "GameCube Library" }
                    }
                } else {
                    TextField("Server", text: $smbURL, prompt: Text("smb://nas.local/share"))
                    TextField("Folder in Share", text: $subpath, prompt: Text("Games/GameCube (optional)"))
                    Text("macOS asks for your credentials and can save them in your Keychain.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .frame(height: kind == .local ? 170 : 190)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Add") { add() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || (kind == .local ? path.isEmpty : smbURL.count < 8))
            }
        }
        .padding(24)
        .frame(width: 480)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            path = url.path
            if name.isEmpty { name = url.lastPathComponent }
        }
    }

    private func add() {
        if kind == .local {
            model.addLibrary(Library(name: name.isEmpty ? URL(fileURLWithPath: path).lastPathComponent : name, kind: .local, path: path))
            dismiss()
            return
        }
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                let mount = try await SMBMounter.mount(smbURL)
                let sub = subpath.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
                let folder = sub.isEmpty ? mount : mount.appendingPathComponent(sub)
                guard FileManager.default.fileExists(atPath: folder.path) else {
                    error = "\(sub) doesn't exist on the share."
                    return
                }
                let host = URL(string: smbURL)?.host ?? "SMB"
                model.addLibrary(Library(name: name.isEmpty ? (sub.isEmpty ? host : (sub as NSString).lastPathComponent) : name,
                                         kind: .smb, path: folder.path, smbURL: smbURL, smbSubpath: sub))
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Activity

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var listHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Activity").font(.headline)
                Spacer()
                Button("Clear") { model.tasks.clearFinished() }
                    .disabled(model.tasks.jobs.allSatisfy(\.isRunning))
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
            if model.tasks.jobs.isEmpty {
                Text("No recent activity").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 60)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.tasks.jobs) { JobRow(job: $0) }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                }
                // A scroll view has no height of its own, so the popover would keep the size it
                // opened with and cut rows off as their progress and detail lines appear.
                .frame(height: min(max(listHeight, 44), 420))
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(14)
        .frame(width: 380)
    }
}

private struct JobRow: View {
    let job: BackgroundJob
    @State private var showLog = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(color)
                Text(job.title).font(.callout.weight(.medium)).lineLimit(2)
                Spacer()
                if job.isRunning {
                    Button { job.cancel() } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Cancel")
                }
            }
            if job.isRunning {
                if let p = job.progress { ProgressView(value: min(max(p, 0), 1)) } else { ProgressView().progressViewStyle(.linear) }
            }
            if !job.detail.isEmpty {
                Text(job.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            if job.log.count > 1 {
                DisclosureGroup("Details", isExpanded: $showLog) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(job.log.enumerated()), id: \.offset) { Text($0.element).font(.caption2.monospaced()) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .font(.caption)
            }
        }
        .padding(10)
        .glassEffect(.regular, in: .rect(cornerRadius: 12))
    }

    private var icon: String {
        switch job.state {
        case .running: return job.symbol
        case .finished: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.octagon.fill"
        case .cancelled: return "slash.circle"
        }
    }
    private var color: Color {
        switch job.state {
        case .running: return .accentColor
        case .finished: return .green
        case .failed: return .red
        case .cancelled: return .secondary
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("verifyFullChecksum") private var verifyFull = false
    @AppStorage("preventFragmentation") private var preventFragmentation = true
    @AppStorage(DiscConverter.preferNKitKey) private var convertToNKit = true
    @State private var cacheCount = 0

    var body: some View {
        Form {
            Section("Installing") {
                Toggle("Verify with full checksums", isOn: $verifyFull)
                Text("By default, games are compared by size and a 64-sample fingerprint. Full checksums read every byte on both sides and are much slower on SD cards.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Write games in one piece on cards with gaps", isOn: $preventFragmentation)
                Text("macOS fills gaps left by deleted files first, which splits new games into many pieces. Cheesy reads the card's free-space map to avoid this. Most card readers need your password once per install.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Converting") {
                Picker("Convert discs to", selection: $convertToNKit) {
                    Text("NKit (smaller)").tag(true)
                    Text("ISO").tag(false)
                }
                Text(convertToNKit
                     ? "NKit leaves out the filler data between a disc's files, so most games take much less space on the card. Swiss boots NKit directly. Full-size ISOs that NKit shrinks by 5% or more are converted when you sync, and every NKit copy is checked to rebuild the original disc exactly. Diagnostic discs always stay ISO."
                     : "Games Swiss can't boot (RVZ, GCZ, WIA, CISO) are converted to full 1.4 GB ISO images. ISO files are copied as they are.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .onChange(of: convertToNKit) {
                for l in model.libraries { l.collection.refreshConverted() }
            }
            Section("Updates") {
                ForEach(model.platform.components, id: \.id) { c in
                    LabeledContent(c.name, value: model.latestReleases[c.id]?.versionLabel ?? "Unknown")
                }
                Button("Check for Updates") { Task { await model.refreshReleases(force: true) } }
            }
            Section("Cache") {
                LabeledContent("Cached discs", value: "\(cacheCount)")
                HStack {
                    Button("Clear Metadata Cache") {
                        Task {
                            await MetadataCache.shared.clear()
                            cacheCount = 0
                            for l in model.libraries { l.refresh() }
                            for d in model.drives { d.collection.scan() }
                        }
                    }
                    Button("Show Support Folder") { NSWorkspace.shared.open(AppPaths.support) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 420)
        .task { cacheCount = await MetadataCache.shared.count }
    }
}

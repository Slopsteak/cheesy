import SwiftUI
import AppKit

enum GameContext {
    case library(LibraryModel)
    case drive(DriveModel)
}

struct GameDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let game: Game
    let context: GameContext
    @State private var tab = 0
    @State private var document = SwissINI()
    @State private var original = SwissINI()
    @State private var saveError: String?

    private var platform: any ConsolePlatform { Platforms.current }

    private var configURL: URL? {
        guard let id = game.metadata?.configID else { return nil }
        switch context {
        case .library(let l): return l.configURL(for: id)
        case .drive(let d): return d.configURL(for: id)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("", selection: $tab) {
                Text("Info").tag(0)
                if platform.gameConfig != nil && game.metadata != nil { Text("\(platform.loaderName) Settings").tag(1) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)
            .padding(.bottom, 8)
            if tab == 0 { info } else if let spec = platform.gameConfig { ConfigEditor(spec: spec, document: $document) }
            footer
        }
        .frame(width: 640, height: 680)
        .onAppear(perform: loadConfig)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            Group {
                if let img = BannerCache.image(game.bannerFile) {
                    Image(nsImage: img).resizable().interpolation(.high).aspectRatio(3, contentMode: .fit)
                } else {
                    Image(systemName: "opticaldisc").font(.largeTitle).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 240, height: 80)
            .clipShape(.rect(cornerRadius: 12))
            .glassEffect(.regular, in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text(game.title).font(.title2.bold()).lineLimit(2)
                if let maker = game.metadata?.maker { Text(maker).foregroundStyle(.secondary) }
                if let d = game.metadata?.gameDescription {
                    Text(d.replacingOccurrences(of: "\n", with: " ")).font(.callout).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            Spacer()
        }
        .padding(20)
    }

    private var info: some View {
        Form {
            if let w = game.metadata?.swissPlayabilityWarning, game.convertedURL == nil {
                Section {
                    Label(w, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    if case .library(let lib) = context, game.format.isConvertible {
                        Button(game.metadata?.convertsToNKit == true ? "Convert to NKit" : "Convert to ISO") {
                            model.convert(game, in: lib); dismiss()
                        }
                    }
                }
            }
            if case .library(let lib) = context, game.metadata?.swissPlayabilityWarning == nil,
               (game.needsConversion && game.convertedURL == nil && game.canConvert) || game.canReconvertToNKit,
               let m = game.metadata, let est = m.nkitSizeEstimate {
                Section {
                    Label("Stored as NKit, this disc takes about \(ByteFormat.string(est)) instead of \(ByteFormat.string(m.discSize)) on a card.",
                          systemImage: "arrow.down.right.and.arrow.up.left")
                    Button("Convert to NKit") { model.convert(game, in: lib); dismiss() }
                }
            }
            Section("Disc") {
                if let m = game.metadata {
                    LabeledContent("Game ID", value: m.gameID)
                    LabeledContent("Region", value: m.region)
                    LabeledContent("Disc", value: "\(m.discNumber + 1)")
                    LabeledContent("Revision", value: "\(m.version)")
                    LabeledContent("Internal Name", value: m.internalName)
                    LabeledContent("Format", value: m.format.displayName)
                    LabeledContent("Disc Size", value: ByteFormat.string(m.discSize))
                    if let est = m.nkitSizeEstimate {
                        LabeledContent("As NKit", value: "about \(ByteFormat.string(est))")
                    }
                    LabeledContent("Audio Streaming", value: m.hasAudioStreaming ? "Yes" : "No")
                } else if let e = game.error {
                    Text(e).foregroundStyle(.red)
                }
            }
            Section("File") {
                LabeledContent("Name", value: game.fileName)
                LabeledContent("Size", value: ByteFormat.string(game.fileSize))
                LabeledContent("Modified", value: game.modified.formatted(date: .abbreviated, time: .shortened))
                if let c = game.convertedURL {
                    LabeledContent("Converted Copy", value: c.lastPathComponent)
                }
                if case .drive(let d) = context, let report = d.fragmentation,
                   let f = report.files.first(where: { d.url.appendingPathComponent($0.path).path == game.url.path }) {
                    LabeledContent("Fragments", value: "\(f.fragments)")
                }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([game.url]) }
            }
        }
        .formStyle(.grouped)
    }

    private var footer: some View {
        HStack {
            if let saveError { Text(saveError).foregroundStyle(.red).font(.callout) }
            if tab == 1, let url = configURL {
                Text(url.path).font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if tab == 1 {
                Button("Save Settings") { saveConfig() }
                    .disabled(document == original)
            }
            Button("Done") {
                if document != original { saveConfig() }
                dismiss()
            }
            .buttonStyle(.glassProminent)
            .keyboardShortcut(.defaultAction)
        }
        .padding(16)
    }

    private func loadConfig() {
        guard let url = configURL, let m = game.metadata, let spec = platform.gameConfig else { return }
        document = (try? SwissINI(contentsOf: url)) ?? spec.makeNew(m.configID, m.displayTitle)
        original = document
    }

    private func saveConfig() {
        guard let url = configURL else { return }
        do {
            try document.write(to: url)
            original = document
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }
}

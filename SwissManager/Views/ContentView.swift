import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var showActivity = false

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 320)
        } detail: {
            detail
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showActivity.toggle()
                } label: {
                    ActivityIndicator(progress: model.tasks.aggregateProgress, running: model.tasks.hasRunning)
                }
                .help("Activity")
                .accessibilityLabel("Activity")
                .popover(isPresented: $showActivity, arrowEdge: .bottom) {
                    ActivityView()
                        .environment(model)
                }
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.tasks.lastError != nil },
                                                            set: { if !$0 { model.tasks.lastError = nil } })) {
            Button("OK") { model.tasks.lastError = nil }
        } message: {
            Text(model.tasks.lastError ?? "")
        }
        .onAppear { DockProgress.shared.track(model.tasks) }
        .onChange(of: model.tasks.hasRunning) { _, running in
            if running { showActivity = true }
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.selection {
        case .library(let id):
            if let lib = model.library(id) {
                LibraryView(library: lib).id(id)
            } else { EmptyStateView() }
        case .drive(let id):
            if let drive = model.drive(id) {
                DriveView(drive: drive).id(id)
            } else { EmptyStateView() }
        case nil:
            EmptyStateView()
        }
    }
}

struct EmptyStateView: View {
    var body: some View {
        ContentUnavailableView {
            Label("No Selection", systemImage: "opticaldisc")
        } description: {
            Text("Add a library with the + button next to Library, or insert a Swiss SD card.")
        }
    }
}

/// Toolbar glyph that turns into a progress ring while jobs run.
struct ActivityIndicator: View {
    var progress: Double?
    var running: Bool

    var body: some View {
        ZStack {
            if running {
                if let progress {
                    Circle().stroke(.secondary.opacity(0.3), lineWidth: 2.5)
                    Circle().trim(from: 0, to: progress)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.smooth, value: progress)
                } else {
                    ProgressView().controlSize(.small)
                }
            } else {
                Image(systemName: "list.bullet.clipboard")
            }
        }
        .frame(width: 18, height: 18)
    }
}

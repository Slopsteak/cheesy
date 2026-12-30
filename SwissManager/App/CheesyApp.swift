import SwiftUI

@main
enum Main {
    static func main() {
        // The same binary doubles as a small privileged helper (raw FAT reads).
        if HelperCommand.runIfRequested() { return }
        CheesyApp.main()
    }
}

struct CheesyApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        Window("Cheesy", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 520)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CardCommands()
            CommandGroup(replacing: .newItem) {
                Button("Add Local Library…") { model.addLibraryKind = .local }
                    .keyboardShortcut("n")
                Button("Add SMB Library…") { model.addLibraryKind = .smb }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                Button("Add \(Platforms.current.loaderName) Drive…") { model.chooseDriveToAdd() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                Button("Refresh") {
                    model.refreshDrives()
                    for l in model.libraries { l.refresh() }
                    for d in model.drives { d.collection.scan() }
                }
                .keyboardShortcut("r")
                Button("Check for Updates") { Task { await model.refreshReleases(force: true) } }
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

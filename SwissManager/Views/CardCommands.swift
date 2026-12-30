import SwiftUI

/// Actions for the card shown in the frontmost window, published by `DriveView`
/// so the menu bar's Card menu mirrors the toolbar's Card Actions menu.
struct CardCommandTarget {
    var name: String
    var loaderName: String
    var canEditSettings: Bool
    var settings: () -> Void
    var health: () -> Void
    var cleanMetadata: () -> Void
    var format: () -> Void
    var showInFinder: () -> Void
    var unmount: () -> Void
}

extension FocusedValues {
    @Entry var cardCommands: CardCommandTarget?
}

struct CardCommands: Commands {
    @FocusedValue(\.cardCommands) private var card

    var body: some Commands {
        CommandMenu("Card") {
            Button("\(card?.loaderName ?? Platforms.current.loaderName) Settings…") { card?.settings() }
                .keyboardShortcut(",", modifiers: [.command, .option])
                .disabled(card?.canEditSettings != true)
            Button("Card Health…") { card?.health() }
                .disabled(card == nil)
            Button("Remove macOS Metadata") { card?.cleanMetadata() }
                .disabled(card == nil)
            Divider()
            Button("Format Card…") { card?.format() }
                .disabled(card == nil)
            Divider()
            Button("Show in Finder") { card?.showInFinder() }
                .disabled(card == nil)
            Button("Clean & Unmount") { card?.unmount() }
                .keyboardShortcut("e")
                .disabled(card == nil)
        }
    }
}

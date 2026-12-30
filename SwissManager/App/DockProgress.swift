import AppKit
import Observation

/// Shows the Activity button's progress as a bar on the Dock icon: the same value
/// (`TaskCenter.aggregateProgress`, the average of every running job that reports progress).
/// The bar disappears when nothing is running or no running job reports progress.
@MainActor
final class DockProgress {
    static let shared = DockProgress()

    private let view = DockProgressView()
    private var shown: Double?
    private var tracking = false

    func track(_ tasks: TaskCenter) {
        guard !tracking else { return }
        tracking = true
        observe(tasks)
    }

    private func observe(_ tasks: TaskCenter) {
        let value = withObservationTracking {
            tasks.hasRunning ? tasks.aggregateProgress : nil
        } onChange: { [weak self] in
            Task { @MainActor in self?.observe(tasks) }
        }
        show(value)
    }

    private func show(_ progress: Double?) {
        // Steps of 0.5% keep the Dock from redrawing for every chunk copied.
        let value = progress.map { (min(max($0, 0), 1) * 200).rounded() / 200 }
        guard value != shown else { return }
        shown = value
        let tile = NSApp.dockTile
        if let value {
            view.progress = value
            if tile.contentView !== view { tile.contentView = view }
        } else {
            tile.contentView = nil
        }
        tile.display()
    }
}

/// The app icon with a progress bar along the bottom, like Finder's copy progress.
final class DockProgressView: NSView {
    var progress: Double = 0

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)

        // The icon's shape fills about the middle 82% of the tile; keep the bar inside it.
        let inset = bounds.width * 0.19
        let height = max(bounds.height * 0.08, 6)
        let track = NSRect(x: bounds.minX + inset, y: bounds.minY + bounds.height * 0.17,
                           width: bounds.width - inset * 2, height: height)
        let radius = height / 2

        let rim = max(bounds.width * 0.008, 1)
        NSColor.white.withAlphaComponent(0.9).setFill()
        NSBezierPath(roundedRect: track.insetBy(dx: -rim, dy: -rim), xRadius: radius + rim, yRadius: radius + rim).fill()
        NSColor(white: 0.18, alpha: 1).setFill()
        NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius).fill()

        guard progress > 0 else { return }
        var fill = track
        fill.size.width = max(track.width * progress, height)  // never narrower than its rounded ends
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius).fill()
    }
}

import AppKit
import Foundation
import os

/// Runs the desktop widget's buttons inside FlacDeck. macOS starts FlacDeck for them when it
/// isn't running; then the music starts without a window popping up, and FlacDeck shows
/// where it is the next time it's opened from the Dock. A button never brings FlacDeck to
/// the front: clicking the widget outside its buttons does that (flacdeck://open).
enum WidgetCommandRunner {
    /// When the last widget button started, so a reopen macOS sends along with it is ignored
    /// (AppDelegate.applicationShouldHandleReopen).
    private(set) static var lastStarted: Date?

    static func run(_ command: WidgetCommand) async {
        let started = Date()
        lastStarted = started
        let app = AppModel.shared
        let wasActive = NSApplication.shared.isActive
        let startedByButton = !wasActive && Date().timeIntervalSince(AppDelegate.launchedAt) < 5
        DebugLog.log("Widget button: \(command.message)\(startedByButton ? " (FlacDeck started for it)" : "")")
        AppLog.app.notice("Widget button \(command.message, privacy: .public): active \(wasActive), window open \(MainWindow.isOpen), just launched \(startedByButton)")
        if startedByButton {
            // Keep the window out of the way; clicking FlacDeck in the Dock shows it.
            NSApplication.shared.hide(nil)
        }
        // Waits for the library and the saved queue when FlacDeck has only just started.
        await app.start()
        app.runWidgetCommand(command)
        // The widget redraws when this returns, so let it see the new song and cover.
        await app.widgetSettled()
        handFocusBack(after: started)
        DebugLog.log("Widget button: \(command.message) done in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
    }

    /// If macOS brought FlacDeck to the front to run the button (it became active just before
    /// or during it), give the front back to the app the person was using.
    private static func handFocusBack(after started: Date) {
        guard NSApplication.shared.isActive,
              let activeSince = AppDelegate.becameActiveAt,
              activeSince > started.addingTimeInterval(-1.5),
              let previous = AppDelegate.previousApp, !previous.isTerminated else { return }
        AppLog.app.notice("Widget button brought FlacDeck forward; back to \(previous.bundleIdentifier ?? "?", privacy: .public)")
        DebugLog.log("Widget button: FlacDeck came forward for it, back to \(previous.localizedName ?? "?")")
        NSApplication.shared.yieldActivation(to: previous)
        previous.activate()
    }
}

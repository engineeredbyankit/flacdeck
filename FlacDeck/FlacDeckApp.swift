import AppKit
import SwiftUI

/// Starts FlacDeck. macOS 15 added scene options that open the library window at every
/// launch and keep the mini player closed until asked for; macOS 14 gets the same from
/// AppKit (see `MainWindow` and `AppDelegate`).
@main
enum FlacDeckMain {
    static func main() {
        DebugLog.startSession()
        if #available(macOS 15, *) {
            FlacDeckApp.main()
        } else {
            FlacDeckAppMacOS14.main()
        }
    }
}

@available(macOS 15, *)
struct FlacDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let app = AppModel.shared

    var body: some Scene {
        // Closing the window keeps the music playing; clicking the Dock icon brings it back.
        WindowGroup("FlacDeck", id: "main") {
            RootView()
                .flacDeckEnvironment(app)
        }
        .defaultSize(width: 1180, height: 760)
        // Open the window at every launch, even when the last session ended with it closed.
        .defaultLaunchBehavior(.presented)
        .commands {
            PlaybackCommands(player: app.player, ui: app.ui, settings: app.settings, sleepTimer: app.sleepTimer,
                             updates: app.updates)
        }

        // A small window that stays on top of other windows.
        Window("Mini Player", id: "mini") {
            MiniPlayerView()
                .flacDeckEnvironment(app)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .windowLevel(.floating)
        .defaultPosition(.topTrailing)
        // The Window menu has its own Mini Player item, with the shortcut (PlaybackCommands).
        .commandsRemoved()
        .defaultLaunchBehavior(.suppressed)
        .handlesExternalEvents(matching: [])

        Settings {
            SettingsView()
                .flacDeckEnvironment(app)
        }
    }
}

/// The same windows on macOS 14. The mini player floats and skips state restoration from
/// AppKit (MiniPlayerView), and the app delegate opens the library window when a launch
/// brings none back.
struct FlacDeckAppMacOS14: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let app = AppModel.shared

    var body: some Scene {
        WindowGroup("FlacDeck", id: "main") {
            RootView()
                .flacDeckEnvironment(app)
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            PlaybackCommands(player: app.player, ui: app.ui, settings: app.settings, sleepTimer: app.sleepTimer,
                             updates: app.updates)
        }

        Window("Mini Player", id: "mini") {
            MiniPlayerView()
                .flacDeckEnvironment(app)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.topTrailing)
        .commandsRemoved()
        .handlesExternalEvents(matching: [])

        Settings {
            SettingsView()
                .flacDeckEnvironment(app)
        }
    }
}

/// The library window. RootView registers its window here, so the mini player and AppKit
/// code bring that window back instead of opening a second one.
enum MainWindow {
    private static let windows = NSHashTable<NSWindow>.weakObjects()
    private static let resizeGuards = NSMapTable<NSWindow, NSKeyValueObservation>.weakToStrongObjects()
    /// SwiftUI only gives `openWindow` to views and menus; the menus leave it here.
    private static var openWindow: OpenWindowAction?

    static func register(_ window: NSWindow) {
        if !windows.contains(window) {
            windows.add(window)
            settleBeforeResizes(window)
            _ = quietsLeavingLists
        }
    }

    /// Draws what's still waiting right before the window gets another size. When an animated change
    /// and a new size come in the same update, SwiftUI puts the old size back and then adds the
    /// difference again and again until AppKit stops the app. That's a fault in macOS (seen in 27.2,
    /// in any window with a list or a toolbar), and tiling the window just as the next song started
    /// was enough to hit it.
    private static func settleBeforeResizes(_ window: NSWindow) {
        let observation = window.observe(\.frame, options: .prior) { window, change in
            guard change.isPrior else { return }
            MainActor.assumeIsolated {
                window.contentView?.layoutSubtreeIfNeeded()
            }
        }
        resizeGuards.setObject(observation, forKey: window)
    }

    /// When a list goes away while its window is being resized, like when the page changes as the
    /// window still glides into a tile, macOS asks the list for its rows once more. SwiftUI has let
    /// go of them by then and stops the app. So the end of a resize only counts for a list when it's
    /// the window's end too.
    private static let quietsLeavingLists: Void = {
        let selector = #selector(NSView.viewDidEndLiveResize)
        guard let method = class_getInstanceMethod(NSTableView.self, selector),
              method != class_getInstanceMethod(NSView.self, selector) else { return }
        typealias Function = @convention(c) (NSTableView, Selector) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Function.self)
        let replacement: @convention(block) (NSTableView) -> Void = { table in
            if table.window?.inLiveResize != true {
                original(table, selector)
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }()

    static func remember(_ action: OpenWindowAction) {
        openWindow = action
    }

    static var isOpen: Bool {
        windows.allObjects.contains { $0.isVisible || $0.isMiniaturized }
    }

    static func contains(_ window: NSWindow) -> Bool {
        windows.contains(window)
    }

    /// A library window has the keyboard.
    static var isKey: Bool {
        windows.allObjects.contains(where: \.isKeyWindow)
    }

    /// Brings an open library window to the front, without opening a new one.
    static func bringForward() {
        if let window = windows.allObjects.first(where: { $0.isVisible || $0.isMiniaturized }) {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        }
        NSApplication.shared.activate()
    }

    #if DEBUG
    /// Debug command `size`.
    static func resizeForDebug(to size: NSSize) {
        guard let window = windows.allObjects.first else { return }
        window.setContentSize(size)
        DebugLog.log("size: asked \(Int(size.width))x\(Int(size.height)), window \(Int(window.frame.width))x\(Int(window.frame.height))")
    }

    /// Debug command `window fullscreen`.
    static func toggleFullScreenForDebug() {
        windows.allObjects.first?.toggleFullScreen(nil)
    }

    /// Debug command `window mini`: opens the mini player, as the toolbar button does.
    static func openMiniForDebug() {
        openWindow?(id: "mini")
    }

    /// Debug command `window close`.
    static func closeForDebug() {
        for window in windows.allObjects where window.isVisible || window.isMiniaturized {
            window.close()
        }
    }
    #endif

    /// Brings the library window to the front, opening it when it's closed.
    static func show(using action: OpenWindowAction? = nil) {
        if let window = windows.allObjects.first(where: { $0.isVisible || $0.isMiniaturized }) {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        } else if let open = action ?? openWindow {
            open(id: "main")
        }
        NSApplication.shared.activate()
    }
}

extension View {
    /// Every shared model, for any FlacDeck window.
    func flacDeckEnvironment(_ app: AppModel) -> some View {
        self
            .environment(app)
            .environment(app.library)
            .environment(app.player)
            .environment(app.ui)
            .environment(app.settings)
            .environment(app.theme)
            .environment(app.history)
            .environment(app.playlists)
            .environment(app.favorites)
            .environment(app.lyrics)
            .environment(app.sleepTimer)
            .environment(app.updates)
    }
}

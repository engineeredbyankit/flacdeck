import SwiftUI

/// The window's toolbar buttons: the sleep timer, the mini player and light/dark mode.
/// Every page carries them itself, the pages that open on top of Folders, Albums and Artists
/// included. Those have their own navigation stack, and a page pushed onto one shows only
/// its own toolbar, so buttons set on the column around the stack vanish there.
struct MainToolbar: ViewModifier {
    @Environment(AppSettings.self) private var settings

    func body(content: Content) -> some View {
        content.toolbar {
            // Gallery and Studio have these buttons in their shells.
            if settings.isGlass {
                if #available(macOS 26, *) {
                    // On the sidebar's glass already, so without glass of its own.
                    ToolbarItem(placement: .navigation) {
                        GlassSidebarButton()
                    }
                    .sharedBackgroundVisibility(GlassSidebarState.shared.isShown ? .hidden : .automatic)
                    // The others at the window's right edge, clear of the sidebar.
                    ToolbarSpacer(.flexible, placement: .primaryAction)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    MainToolbarButtons()
                }
            }
        }
    }
}

/// The sleep timer, the mini player and light/dark mode.
struct MainToolbarButtons: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SleepTimerMenu()
        Button {
            openWindow(id: "mini")
        } label: {
            Label("Mini Player", systemImage: "pip")
        }
        .help("Open the mini player (⌥⌘M)")
        if settings.showThemeButton {
            Button {
                settings.toggleLightDark()
            } label: {
                Label(scheme == .dark ? "Light Mode" : "Dark Mode", systemImage: scheme == .dark ? "sun.max" : "moon")
            }
            .help(scheme == .dark ? "Switch to light mode" : "Switch to dark mode")
        }
    }
}

extension View {
    /// The window's toolbar buttons, for a page (see MainToolbar).
    func mainToolbar() -> some View {
        modifier(MainToolbar())
    }
}

/// The sleep timer in the toolbar: a moon that turns into a countdown while it runs.
struct SleepTimerMenu: View {
    @Environment(SleepTimer.self) private var sleepTimer

    var body: some View {
        Menu {
            SleepTimerItems()
        } label: {
            Label(sleepTimer.summary ?? "Sleep Timer", systemImage: sleepTimer.isActive ? "moon.zzz.fill" : "moon.zzz")
        }
        .help(sleepTimer.summary ?? "Sleep timer: pause the music after a while")
    }
}

/// The sleep timer choices, for the toolbar and the Playback menu.
struct SleepTimerItems: View {
    @Environment(SleepTimer.self) private var sleepTimer

    var body: some View {
        if let summary = sleepTimer.summary {
            Text(summary)
            Button("Turn Off Sleep Timer") {
                sleepTimer.cancel()
            }
            Divider()
        }
        ForEach(SleepChoice.presets, id: \.self) { choice in
            Button(choice.title) {
                sleepTimer.start(choice)
            }
        }
    }
}

extension View {
    /// Pages show their own big title, so the toolbar shows none (the window keeps its title
    /// for the Window menu). In full screen the toolbar shows when the pointer goes to the top
    /// of the screen, with the menu bar: macOS draws a full screen toolbar on a dark bar of its
    /// own, over the window's black, silver or Liquid Glass background. macOS 15 and later.
    @ViewBuilder
    func hidesToolbarTitle() -> some View {
        if #available(macOS 15, *) {
            toolbar(removing: .title)
                .windowToolbarFullScreenVisibility(.onHover)
        } else {
            self
        }
    }
}

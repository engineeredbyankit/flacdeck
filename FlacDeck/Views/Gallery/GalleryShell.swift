import AppKit
import SwiftUI

/// The Gallery look: the player in a panel on the left, the sections as tabs along the top.
/// Both go up to the window's top edge, behind the traffic lights.
struct GalleryShell: View {
    @Environment(\.colorScheme) private var scheme
    @State private var hostWindow = HostWindow()
    /// In full screen the safe area is the menu bar, when this Mac always shows it there. In a
    /// window it's the empty title bar, which the player and the tabs use.
    @State private var isFullScreen = false

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                GalleryPlayer()
                    .frame(width: GalleryLayout.panelWidth)
                VStack(spacing: 0) {
                    GalleryTopBar(width: geometry.size.width - GalleryLayout.panelWidth)
                        .frame(height: GalleryLayout.barHeight)
                    PageContent()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .ignoresSafeArea(.container, edges: isFullScreen ? [] : .top)
        // The title bar's 32 points come on top of this height.
        .frame(minWidth: 960, minHeight: 580)
        .toolbarBackground(.hidden, for: .windowToolbar)
        .background {
            WindowConfigurator { window in
                if hostWindow.window !== window {
                    hostWindow.window = window
                    isFullScreen = window.styleMask.contains(.fullScreen)
                }
                if !window.styleMask.contains(.fullSizeContentView) {
                    window.styleMask.insert(.fullSizeContentView)
                }
                TitleBarPassThrough.install(in: window)
            }
        }
        .onDisappear {
            // Another look was picked: its toolbar needs the normal title bar.
            if let window = hostWindow.window {
                TitleBarPassThrough.remove(from: window)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { note in
            if note.object as? NSWindow === hostWindow.window {
                isFullScreen = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { note in
            if note.object as? NSWindow === hostWindow.window {
                isFullScreen = false
            }
        }
    }
}

import AppKit
import SwiftUI

/// The Liquid Glass look: the sections and playlists on a floating sheet of glass, and the player
/// in a glass bar floating over the bottom of each page (playerBarInset).
struct GlassShell: View {
    let hostWindow: HostWindow
    @Environment(UIState.self) private var ui
    /// In full screen the toolbar only shows when the pointer is at the top of the screen
    /// (hidesToolbarTitle), so the pages keep its height free above them, like in a window.
    @State private var fullScreenTopSpace: CGFloat = 0

    /// The free space around the sheet of glass.
    private static let margin: CGFloat = 8

    var body: some View {
        let sidebar = GlassSidebarState.shared
        GeometryReader { geometry in
            let titleBar = geometry.safeAreaInsets.top
            HStack(spacing: 0) {
                if sidebar.isShown {
                    GlassSidebar(topSpace: titleBar + fullScreenTopSpace)
                        .frame(width: sidebar.width)
                        .padding([.leading, .vertical], Self.margin)
                        .padding(.top, -titleBar)
                        .overlay(alignment: .trailing) {
                            edge(sidebar)
                        }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                        .zIndex(1)
                }
                // Each page puts the player bar under itself (playerBarInset): around the pages it
                // would vanish as soon as a folder, album or artist opens. The toolbar buttons are
                // on each page too (mainToolbar), for the same reason.
                PageContent()
                    .safeAreaPadding(.top, fullScreenTopSpace)
                    .hidesToolbarTitle()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: sidebar.isShown ? 960 : 740, minHeight: 540)
        .onChange(of: ui.searchFocusRequest) {
            showSearch(sidebar)
        }
        .onAppear {
            // The look was picked while the window was in full screen already.
            if #available(macOS 15, *), hostWindow.window?.styleMask.contains(.fullScreen) == true {
                fullScreenTopSpace = 52
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { note in
            guard #available(macOS 15, *), let window = note.object as? NSWindow, window === hostWindow.window else { return }
            // Still in a window here: the title bar and toolbar take what the content doesn't.
            fullScreenTopSpace = max(window.frame.height - window.contentLayoutRect.height, 0)
            DebugLog.log("Full screen: \(Int(fullScreenTopSpace)) pt kept free above the pages")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { note in
            guard let window = note.object as? NSWindow, window === hostWindow.window else { return }
            fullScreenTopSpace = 0
        }
    }

    /// ⌘F with the sidebar hidden: show it, then ask again once its search field is there.
    private func showSearch(_ sidebar: GlassSidebarState) {
        guard !sidebar.isShown else { return }
        sidebar.toggle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            ui.searchFocusRequest += 1
        }
    }

    /// Dragging the sidebar's edge makes it wider or narrower.
    private func edge(_ sidebar: GlassSidebarState) -> some View {
        ResizeEdge(width: sidebar.width) { width in
            sidebar.width = min(max(width, GlassSidebarState.widths.lowerBound), GlassSidebarState.widths.upperBound)
        }
        .frame(width: 10)
        .offset(x: 5)
        .accessibilityHidden(true)
    }
}

/// A strip that's dragged left and right. AppKit, so it gets the mouse before the lists beside it,
/// and the pointer changes over it on every macOS.
private struct ResizeEdge: NSViewRepresentable {
    let width: CGFloat
    let onChange: (CGFloat) -> Void

    func makeNSView(context: Context) -> EdgeView { EdgeView() }

    func updateNSView(_ view: EdgeView, context: Context) {
        view.width = width
        view.onChange = onChange
    }

    final class EdgeView: NSView {
        var width: CGFloat = 0
        var onChange: ((CGFloat) -> Void)?
        private var start: (x: CGFloat, width: CGFloat)?

        override var mouseDownCanMoveWindow: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func mouseDown(with event: NSEvent) {
            start = (event.locationInWindow.x, width)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            onChange?(start.width + event.locationInWindow.x - start.x)
        }

        override func mouseUp(with event: NSEvent) {
            start = nil
        }
    }
}

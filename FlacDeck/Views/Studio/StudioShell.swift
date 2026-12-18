import AppKit
import SwiftUI

/// The Studio look: small section icons on the left, the page in the middle, the player and Up
/// Next on the right. The page and the player are rounded panels on a darker window (dark) or
/// white ones on light grey (light), with no glass anywhere.
struct StudioShell: View {
    @Environment(UIState.self) private var ui
    @Environment(PlayerController.self) private var player
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme
    @State private var hostWindow = HostWindow()
    /// In full screen the menu bar and the title bar come down over the window's top while the
    /// pointer is up there, so the panels start that much lower.
    @State private var fullScreenTopSpace: CGFloat = 0
    @State private var isFullScreen = false

    static let gap: CGFloat = 8
    static let railWidth: CGFloat = 76
    static let panelRadius: CGFloat = 12

    var body: some View {
        let colors = StudioColors(scheme)
        GeometryReader { geometry in
            let playerWidth = min(max(geometry.size.width * 0.255, 268), 340).rounded()
            let height = geometry.size.height - fullScreenTopSpace - Self.gap * 2
            HStack(spacing: 0) {
                StudioRail(lightsSpace: isFullScreen ? 4 : 30)
                    .frame(width: Self.railWidth)
                VStack(spacing: 0) {
                    StudioTopBar()
                    PageContent()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .background(alignment: .top) { pageBackground(colors) }
                .clipShape(RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous))
                .padding(.trailing, Self.gap)
                StudioPlayer(width: playerWidth, height: max(height, 0))
                    .background(colors.panel)
                    .clipShape(RoundedRectangle(cornerRadius: Self.panelRadius, style: .continuous))
                    .padding(.trailing, Self.gap)
            }
            .padding(.vertical, Self.gap)
            .padding(.top, fullScreenTopSpace)
        }
        // The panels go up to the window's top, beside the traffic lights. In full screen a menu
        // bar that always shows keeps its place.
        .ignoresSafeArea(.container, edges: isFullScreen ? [] : .top)
        .frame(minWidth: 900, minHeight: 560)
        .background {
            ZStack {
                colors.window
                WindowDragArea()
            }
            .ignoresSafeArea()
        }
        .background {
            WindowConfigurator { window in
                hostWindow.window = window
                // The look was picked while the window was in full screen already.
                if window.styleMask.contains(.fullScreen), !isFullScreen {
                    DispatchQueue.main.async {
                        isFullScreen = true
                        fullScreenTopSpace = 32
                    }
                }
            }
        }
        .toolbarBackground(.hidden, for: .windowToolbar)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { note in
            guard let window = note.object as? NSWindow, window === hostWindow.window else { return }
            fullScreenTopSpace = max(window.frame.height - window.contentLayoutRect.height, 24)
            isFullScreen = true
            DebugLog.log("Full screen: \(Int(fullScreenTopSpace)) pt kept free above the panels")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { note in
            guard let window = note.object as? NSWindow, window === hostWindow.window else { return }
            fullScreenTopSpace = 0
            isFullScreen = false
        }
    }

    /// The page's panel. Now Playing has a breath of the cover's color at its top.
    private func pageBackground(_ colors: StudioColors) -> some View {
        ZStack(alignment: .top) {
            colors.panel
            WindowDragArea()
            if ui.sidebar == .nowPlaying, !ui.showsSearchResults, player.currentTrack != nil,
               let color = theme.coverColor(for: scheme) {
                LinearGradient(colors: [color.opacity(scheme == .dark ? 0.20 : 0.14), color.opacity(0)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 360)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// The colors Studio has besides the shared ones.
struct StudioColors {
    let isDark: Bool

    init(_ scheme: ColorScheme) {
        isDark = scheme == .dark
    }

    /// Behind the panels.
    var window: Color { Color(hex: isDark ? 0x0B0C0E : 0xE4E6EB) }
    var panel: Color { Palette(dark: isDark).windowTop }
    /// A tile on a panel.
    var tile: Color { Palette(dark: isDark).panel }
    var tileHover: Color { Color(hex: isDark ? 0x292C33 : 0xE3E6EB) }
    /// A row under the pointer.
    var rowHover: Color { isDark ? .white.opacity(0.06) : .black.opacity(0.045) }
    /// The section that's open, on the window.
    var railOn: Color { isDark ? Color(hex: 0x22252B) : .white }
    /// Orange notes about the sound: a deeper orange on white, to stay easy to read.
    var warning: Color { isDark ? Color(hex: 0xFFA94D) : Color(hex: 0xB65400) }
}

/// Drags the window, and zooms it with a double-click (or what System Settings has for that):
/// what a title bar does, for the empty parts around the panels and at the page's top.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            // A click on nothing takes the cursor out of the search field.
            window.makeFirstResponder(nil)
            guard event.clickCount == 2 else {
                window.performDrag(with: event)
                return
            }
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window.performMiniaturize(nil)
            case "None": break
            default: window.performZoom(nil)
            }
        }
    }
}

/// The sections, as icons with small names.
private struct StudioRail: View {
    /// The room for the traffic lights.
    let lightsSpace: CGFloat
    @Environment(UIState.self) private var ui
    @Environment(PlaylistModel.self) private var playlists
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 2) {
            BrandLogo(size: 32)
                .padding(.top, lightsSpace)
                .padding(.bottom, 8)
            item("Home", "house", .home, help: "Home (⌘0)")
            item("Playing", "waveform", .nowPlaying, help: "Now Playing (⇧⌘P)")
            item("Playlists", "music.note.list", .playlists, help: "Playlists. Right-click to go to one.")
                .contextMenu { playlistMenu }
            item("Folders", "folder", .folders, help: "Folders (⌘1)")
            item("Albums", "square.stack", .albums, help: "Albums (⌘3)")
            item("Artists", "music.mic", .artists, help: "Artists (⌘4)")
            item("Songs", "music.note", .allSongs, help: "All Songs (⌘2)")
            item("Favorites", "heart", .favorites, help: "Favorites (⌘5)")
            Spacer(minLength: 0)
            SettingsLink {
                RailLabel(title: "Settings", symbol: "gearshape")
            }
            .buttonStyle(RailButtonStyle(isOn: false))
            .help("FlacDeck settings (⌘,)")
            .accessibilityLabel("Settings")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    private func item(_ title: String, _ symbol: String, _ section: SidebarItem, help: String) -> some View {
        let isOn = isOpen(section)
        return Button {
            open(section)
        } label: {
            RailLabel(title: title, symbol: symbol)
        }
        .buttonStyle(RailButtonStyle(isOn: isOn))
        .help(help)
        .accessibilityLabel(section == .nowPlaying ? "Now Playing" : section == .allSongs ? "All Songs" : title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// A playlist that's open marks Playlists.
    private func isOpen(_ section: SidebarItem) -> Bool {
        if section == .playlists, case .playlist = ui.sidebar { return true }
        return (ui.sidebar ?? .home) == section
    }

    /// The section that's open already goes back to its top, and leaves the search.
    private func open(_ section: SidebarItem) {
        // Out of the search field, so Space plays and pauses again.
        NSApplication.shared.keyWindow?.makeFirstResponder(nil)
        if ui.sidebar == section {
            ui.searchText = ""
            ui.closePages()
        } else {
            ui.sidebar = section
        }
    }

    @ViewBuilder
    private var playlistMenu: some View {
        ForEach(playlists.playlists) { playlist in
            Button(playlist.name) {
                ui.sidebar = .playlist(playlist.id)
            }
        }
        if !playlists.playlists.isEmpty {
            Divider()
        }
        Button("New Playlist") {
            ui.newPlaylistRequest += 1
        }
    }
}

private struct RailLabel: View {
    let title: String
    let symbol: String

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .frame(height: 21)
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
        }
        .frame(width: 62, height: 48)
    }
}

private struct RailButtonStyle: ButtonStyle {
    let isOn: Bool

    func makeBody(configuration: Configuration) -> some View {
        Face(isOn: isOn, configuration: configuration)
    }

    private struct Face: View {
        let isOn: Bool
        let configuration: Configuration
        @Environment(\.colorScheme) private var scheme
        @State private var hovering = false

        var body: some View {
            let colors = StudioColors(scheme)
            let palette = Palette(scheme)
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            configuration.label
                .foregroundStyle(isOn || hovering ? palette.text : palette.secondaryText)
                .background {
                    if isOn {
                        shape.fill(colors.railOn)
                            .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.08), radius: 2, y: 1)
                    } else if hovering {
                        shape.fill(colors.rowHover)
                    }
                }
                .contentShape(shape)
                .opacity(configuration.isPressed ? 0.7 : 1)
                .onHover { hovering = $0 }
        }
    }
}

/// The slim row above every page: the search field, what the library is doing, and the sleep
/// timer, mini player and light/dark buttons.
private struct StudioTopBar: View {
    @Environment(UIState.self) private var ui
    @Environment(LibraryModel.self) private var library
    @Environment(SleepTimer.self) private var sleepTimer
    @Environment(\.colorScheme) private var scheme
    @FocusState private var searchFocused: Bool
    @State private var gaveFocusBack = false

    var body: some View {
        @Bindable var ui = ui
        let palette = Palette(scheme)
        HStack(spacing: 12) {
            SearchBox(text: $ui.searchText, focused: $searchFocused)
                .frame(minWidth: 130, idealWidth: 260, maxWidth: 260)
            Spacer(minLength: 0)
            if !library.statusText.isEmpty {
                HStack(spacing: 6) {
                    if library.isScanning {
                        ProgressView().controlSize(.mini)
                    }
                    Text(library.statusText)
                        .lineLimit(1)
                }
                .layoutPriority(1)
                .help(library.statusText)
            }
            if let summary = sleepTimer.summary {
                Text(summary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .help("Sleep timer. Turn it off with the moon button or in the Playback menu.")
            }
            HStack(spacing: 2) {
                MainToolbarButtons()
            }
            .labelStyle(.iconOnly)
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(StudioIconStyle())
            .fixedSize()
        }
        .font(.system(size: 12))
        .foregroundStyle(palette.secondaryText)
        .padding(.leading, PageStyle.studio.side)
        // The last icon's picture, not its hover box, ends where the page does.
        .padding(.trailing, PageStyle.studio.side - 7)
        .frame(height: 30)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .onChange(of: ui.searchFocusRequest) {
            gaveFocusBack = true
            searchFocused = true
        }
        // A new window puts the cursor in its first text field, and Space would type there
        // instead of playing. Only a click or ⌘F should.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            guard !gaveFocusBack else { return }
            DispatchQueue.main.async {
                guard !gaveFocusBack, searchFocused else { return }
                gaveFocusBack = true
                searchFocused = false
            }
        }
    }
}

/// A plain symbol that gets a soft box under the pointer.
struct StudioIconStyle: ButtonStyle {
    var side: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        Face(side: side, configuration: configuration)
    }

    private struct Face: View {
        let side: CGFloat
        let configuration: Configuration
        @Environment(\.colorScheme) private var scheme
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            let palette = Palette(scheme)
            configuration.label
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(hovering ? palette.text : palette.secondaryText)
                .frame(width: side, height: side)
                .background {
                    if hovering && isEnabled {
                        RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.field)
                    }
                }
                .contentShape(Rectangle())
                .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.4)
                .onHover { hovering = $0 }
        }
    }
}

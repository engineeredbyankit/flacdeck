import AppKit
import SwiftUI

/// The Liquid Glass look: a sidebar with the sections and playlists, and the player in a bar
/// floating over the bottom of each page (playerBarInset).
struct GlassShell: View {
    let hostWindow: HostWindow
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(PlaylistModel.self) private var playlists
    @Environment(ThemeModel.self) private var theme
    @Environment(SleepTimer.self) private var sleepTimer
    @Environment(\.colorScheme) private var scheme
    @FocusState private var searchFocused: Bool
    /// In full screen the toolbar only shows when the pointer is at the top of the screen
    /// (hidesToolbarTitle), so the pages keep its height free above them, like in a window.
    @State private var fullScreenTopSpace: CGFloat = 0

    private var palette: Palette {
        Palette(scheme, glass: settings.isGlass)
    }

    var body: some View {
        @Bindable var ui = ui
        NavigationSplitView {
            List(selection: $ui.sidebar) {
                Section("Library") {
                    sidebarRow("Home", "house", .home)
                    sidebarRow("Now Playing", "waveform", .nowPlaying)
                    sidebarRow("Folders", "folder", .folders)
                    sidebarRow("Albums", "square.stack", .albums)
                    sidebarRow("Artists", "music.mic", .artists)
                    sidebarRow("All Songs", "music.note", .allSongs)
                    sidebarRow("Favorites", "heart", .favorites)
                }
                Section("Playlists") {
                    ForEach(playlists.playlists) { playlist in
                        Label {
                            HStack(spacing: 6) {
                                Text(playlist.name)
                                Spacer(minLength: 0)
                                PlayingMark(context: .playlist(playlist.id))
                            }
                        } icon: {
                            Image(systemName: "music.note.list")
                        }
                            .tag(SidebarItem.playlist(playlist.id))
                            .contextMenu {
                                PlaylistMenu(id: playlist.id)
                            }
                    }
                    Button {
                        ui.newPlaylistRequest += 1
                    } label: {
                        Label("New Playlist", systemImage: "plus")
                            .foregroundStyle(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            // Sidebar icons are grey, or take the song's color with the From the cover accent.
            .listItemTint(settings.usesCoverColors ? theme.accent(for: scheme, settings: settings) : palette.icon)
            .navigationSplitViewColumnWidth(min: 200, ideal: 228, max: 300)
            .safeAreaInset(edge: .top, spacing: 0) {
                sidebarHeader
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                sidebarFooter
            }
            // Each column gets its safe area from the window, so both take the full screen space.
            .safeAreaPadding(.top, fullScreenTopSpace)
        } detail: {
            // Each page puts the player bar under itself (playerBarInset): on the detail
            // column it would vanish as soon as a folder, album or artist opens.
            // The toolbar buttons are on each page too (mainToolbar): a toolbar on the detail
            // column goes away when a folder, album or artist page opens on top of it.
            PageContent()
                .safeAreaPadding(.top, fullScreenTopSpace)
                .hidesToolbarTitle()
        }
        .onChange(of: ui.searchFocusRequest) {
            searchFocused = true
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

    private func sidebarRow(_ title: String, _ symbol: String, _ item: SidebarItem) -> some View {
        Label(title, systemImage: symbol)
            .tag(item)
    }

    /// The icon and name, then the search field.
    private var sidebarHeader: some View {
        @Bindable var ui = ui
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                BrandLogo(size: 26)
                Text("FlacDeck")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(-0.15)
                    .foregroundStyle(palette.text)
            }
            .padding(.horizontal, 8)
            SearchBox(text: $ui.searchText, focused: $searchFocused)
        }
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !library.statusText.isEmpty {
                HStack(spacing: 6) {
                    if library.isScanning {
                        ProgressView().controlSize(.small)
                    }
                    Text(library.statusText)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
            }
            if let summary = sleepTimer.summary {
                Label(summary, systemImage: "moon.zzz")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .help("Sleep timer. Turn it off in the toolbar or the Playback menu.")
            }
            SettingsLink {
                Label("Settings", systemImage: "gearshape")
                    .foregroundStyle(palette.secondaryText)
            }
            .buttonStyle(.plain)
            .help("FlacDeck settings (⌘,)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

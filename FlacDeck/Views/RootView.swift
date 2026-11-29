import AppKit
import SwiftUI
import os

struct RootView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(PlaylistModel.self) private var playlists
    @Environment(ThemeModel.self) private var theme
    @Environment(SleepTimer.self) private var sleepTimer
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var scheme
    @State private var searchText = ""
    /// Follows isSearching. When a page is open (an album, artist or folder), a moment
    /// later: the page closes first, or it stays on top of the results.
    @State private var showsSearchResults = false
    @FocusState private var searchFocused: Bool
    @State private var showingNewPlaylist = false
    @State private var newPlaylistName = ""
    @State private var renamingID: Int64?
    @State private var renameText = ""
    @State private var deletingID: Int64?
    /// In full screen the toolbar only shows when the pointer is at the top of the screen
    /// (hidesToolbarTitle), so the pages keep its height free above them, like in a window.
    @State private var fullScreenTopSpace: CGFloat = 0
    @State private var hostWindow = HostWindow()

    var body: some View {
        splitView
            .songTint()
            .windowBackground()
            .background {
                WindowConfigurator { window in
                    MainWindow.register(window)
                    hostWindow.window = window
                    // Each page shows its own big title, so the toolbar shows none.
                    if window.titleVisibility != .hidden {
                        window.titleVisibility = .hidden
                    }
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
            // Clicking the desktop widget outside its buttons opens flacdeck://open. This window
            // takes it when it's open; when it isn't, SwiftUI opens one for it.
            .onOpenURL { url in
                guard url.scheme == "flacdeck" else { return }
                DebugLog.log("Opened by \(url.absoluteString)")
                AppLog.app.notice("Opened by the widget")
                DispatchQueue.main.async {
                    MainWindow.bringForward()
                }
            }
            .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
            .overlay {
                if library.needsFolderChoice {
                    ChooseFolderView()
                }
            }
            .onChange(of: ui.newPlaylistRequest) {
                startNewPlaylist()
            }
            .alert("New Playlist", isPresented: $showingNewPlaylist) {
                TextField("Name", text: $newPlaylistName)
                Button("Create") {
                    if let id = playlists.create(named: newPlaylistName) {
                        ui.sidebar = .playlist(id)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename Playlist", isPresented: renaming) {
                TextField("Name", text: $renameText)
                Button("Rename") {
                    if let renamingID {
                        playlists.rename(renamingID, to: renameText)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(deleteTitle, isPresented: deleting) {
                Button("Delete Playlist", role: .destructive) {
                    if let deletingID {
                        if ui.sidebar == .playlist(deletingID) {
                            ui.sidebar = .home
                        }
                        playlists.delete(deletingID)
                    }
                }
            } message: {
                Text("The songs stay in your library. Only the playlist goes.")
            }
    }

    private var palette: Palette {
        Palette(scheme, glass: settings.isGlass)
    }

    private var splitView: some View {
        @Bindable var ui = ui
        return NavigationSplitView {
            List(selection: $ui.sidebar) {
                Section("Library") {
                    sidebarRow("Home", "house", .home)
                    sidebarRow("Now Playing", "waveform", .nowPlaying)
                    sidebarRow("Folders", "folder", .folders)
                    sidebarRow("Albums", "square.stack", .albums)
                    sidebarRow("Artists", "music.mic", .artists)
                    sidebarRow("All Songs", "music.note", .allSongs)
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
                                Button("Play") {
                                    playPlaylist(playlist.id, shuffled: false)
                                }
                                Button("Shuffle") {
                                    playPlaylist(playlist.id, shuffled: true)
                                }
                                Divider()
                                Button("Rename…") {
                                    renameText = playlist.name
                                    renamingID = playlist.id
                                }
                                Button("Delete Playlist…", role: .destructive) {
                                    deletingID = playlist.id
                                }
                            }
                    }
                    Button {
                        startNewPlaylist()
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
            detail
                .safeAreaPadding(.top, fullScreenTopSpace)
                .hidesToolbarTitle()
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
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
        }
        .onChange(of: ui.searchFocusRequest) {
            searchFocused = true
        }
        .onChange(of: ui.sidebar) {
            searchText = ""
        }
        .onChange(of: isSearching) {
            guard isSearching, ui.hasOpenPages else {
                showsSearchResults = isSearching
                return
            }
            var instant = Transaction()
            instant.disablesAnimations = true
            withTransaction(instant) {
                ui.closePages()
            }
            DispatchQueue.main.async {
                showsSearchResults = isSearching
            }
        }
    }

    private func sidebarRow(_ title: String, _ symbol: String, _ item: SidebarItem) -> some View {
        Label(title, systemImage: symbol)
            .tag(item)
    }

    /// The icon and name, then the search field.
    private var sidebarHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image("BrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)
                    .accessibilityHidden(true)
                Text("FlacDeck")
                    .font(.system(size: 15, weight: .bold))
                    .tracking(-0.15)
                    .foregroundStyle(palette.text)
            }
            .padding(.horizontal, 8)
            SearchBox(text: $searchText, focused: $searchFocused)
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

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    @ViewBuilder
    private var detail: some View {
        if showsSearchResults {
            SearchResultsView(query: searchText)
        } else {
            switch ui.sidebar ?? .home {
            case .home:
                HomeView()
            case .nowPlaying:
                NowPlayingView()
            case .folders:
                FoldersView()
            case .albums:
                AlbumsView()
            case .artists:
                ArtistsView()
            case .allSongs:
                AllSongsView()
            case .playlist(let id):
                PlaylistView(playlistID: id)
                    .id(id)
            }
        }
    }

    private func startNewPlaylist() {
        newPlaylistName = playlists.uniqueName("New Playlist")
        showingNewPlaylist = true
    }

    private func playPlaylist(_ id: Int64, shuffled: Bool) {
        let tracks = playlists.tracks(in: id, library: library)
        if shuffled {
            player.shufflePlay(tracks, context: .playlist(id))
        } else {
            player.play(tracks, startAt: 0, shuffled: false, context: .playlist(id))
        }
    }

    private var renaming: Binding<Bool> {
        Binding(get: { renamingID != nil }, set: { if !$0 { renamingID = nil } })
    }

    private var deleting: Binding<Bool> {
        Binding(get: { deletingID != nil }, set: { if !$0 { deletingID = nil } })
    }

    private var deleteTitle: String {
        let name = deletingID.flatMap { playlists.playlist(id: $0)?.name } ?? "this playlist"
        return "Delete “\(name)”?"
    }
}

/// The search field at the top of the sidebar. ⌘F focuses it, Escape clears it.
struct SearchBox: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.secondaryText)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(focused)
                .onExitCommand {
                    text = ""
                }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .help("Clear the search")
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.field))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search songs")
        .help("Search titles, artists, albums and folders (⌘F)")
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

struct ChooseFolderView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        ZStack {
            Rectangle()
                .fill(palette.windowTop.opacity(0.94))
            VStack(spacing: 14) {
                Image("BrandIcon")
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 72, height: 72)
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 5)
                Text("Choose your music folder")
                    .font(.title2.bold())
                    .foregroundStyle(palette.text)
                Text("FlacDeck shows every song in it, folder by folder, and keeps up when you add or remove files. You can add more folders later in Settings, from other drives too.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(palette.secondaryText)
                    .frame(maxWidth: 360)
                Button {
                    library.chooseFolders()
                } label: {
                    Text("Choose Folder…")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.onMetal)
                        .padding(.horizontal, 18)
                        .frame(height: 34)
                        .background(Capsule().fill(palette.metal))
                        .shadow(color: palette.metalShadow, radius: 6, y: 3)
                }
                .buttonStyle(MetalPressStyle())
            }
            .padding(40)
        }
    }
}

/// The window a view is in, kept without making SwiftUI update the view when it's set.
final class HostWindow {
    weak var window: NSWindow?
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

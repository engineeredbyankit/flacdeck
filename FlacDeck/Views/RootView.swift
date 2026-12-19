import AppKit
import SwiftUI
import os

struct RootView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(PlaylistModel.self) private var playlists
    @Environment(AppModel.self) private var app
    @State private var showingNewPlaylist = false
    @State private var newPlaylistName = ""
    @State private var savingUpNext = false
    @State private var upNextName = ""
    @State private var upNextPaths: [String] = []
    @State private var upNextLeftOut = 0
    @State private var renameText = ""
    @State private var hostWindow = HostWindow()
    /// Another number makes the look's shell anew. The open pages stay: they live in UIState.
    @State private var shellVersion = 0
    @State private var changedInFullScreen = false

    var body: some View {
        @Bindable var ui = ui
        shell
            .songTint()
            .windowBackground()
            .playsDroppedMusic()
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
            // Clicking the desktop widget outside its buttons opens flacdeck://open. This window
            // takes it when it's open; when it isn't, SwiftUI opens one for it.
            // Music opened from Finder comes here too: SwiftUI gives this window the first file
            // and the app delegate the rest (AppDelegate.application(_:open:)).
            .onOpenURL { url in
                if url.isFileURL {
                    app.collectOpened([url])
                    return
                }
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
            .onChange(of: ui.renamingPlaylist) {
                renameText = ui.renamingPlaylist.flatMap { playlists.playlist(id: $0)?.name } ?? ""
            }
            // A window opened later starts without this one's search.
            .onDisappear {
                ui.endSearch()
            }
            .onChange(of: ui.isSearching) {
                showSearchResults()
            }
            .onChange(of: ui.saveUpNextRequest) {
                // The songs as they are now: the next song starting while the name is typed
                // doesn't change what gets saved. Songs opened from outside the library
                // can't go in a playlist.
                let upcoming = player.upNext.map(\.track)
                upNextPaths = upcoming.filter(\.isInLibrary).map(\.path)
                upNextLeftOut = upcoming.count - upNextPaths.count
                guard !upNextPaths.isEmpty else { return }
                upNextName = playlists.uniqueName("Up Next")
                savingUpNext = true
            }
            .alert("Save Up Next as a Playlist", isPresented: $savingUpNext) {
                TextField("Name", text: $upNextName)
                Button("Save") {
                    playlists.create(named: upNextName, paths: upNextPaths)
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(upNextMessage)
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
            .sheet(item: $ui.infoTrack) { track in
                SongInfoView(track: track)
                    .sheetBackground()
            }
            .alert(ui.importReport?.title ?? "", isPresented: showingReport) {
                Button("OK") {}
            } message: {
                Text(ui.importReport?.message ?? "")
            }
            .alert("Rename Playlist", isPresented: renaming) {
                TextField("Name", text: $renameText)
                Button("Rename") {
                    if let id = ui.renamingPlaylist {
                        playlists.rename(id, to: renameText)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(deleteTitle, isPresented: deleting) {
                Button("Delete Playlist", role: .destructive) {
                    if let id = ui.deletingPlaylist {
                        if ui.sidebar == .playlist(id) {
                            ui.sidebar = .home
                        }
                        playlists.delete(id)
                    }
                }
            } message: {
                Text("The songs stay in your library. Only the playlist goes.")
            }
    }

    /// The window's frame for the look that's on: where the sections, the search field and the
    /// player are. The pages inside come from PageContent.
    private var shell: some View {
        Group {
            switch settings.look {
            case .glass: GlassShell(hostWindow: hostWindow)
            case .gallery: GalleryShell()
            case .studio: StudioShell()
            }
        }
        .id(shellVersion)
        .onChange(of: settings.look) {
            hostWindow.keepSize()
            changedInFullScreen = hostWindow.window?.styleMask.contains(.fullScreen) ?? false
        }
        // A look picked in full screen doesn't get its toolbar back when the window leaves full
        // screen: macOS took the toolbar over from the look before. Made anew, it does.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            guard changedInFullScreen, note.object as? NSWindow === hostWindow.window else { return }
            changedInFullScreen = false
            shellVersion += 1
        }
    }

    /// When a page is open (an album, artist or folder), the results come a moment later: the
    /// page closes first, or it stays on top of them.
    private func showSearchResults() {
        guard ui.isSearching, ui.hasOpenPages else {
            ui.showsSearchResults = ui.isSearching
            return
        }
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            ui.closePages()
        }
        DispatchQueue.main.async {
            ui.showsSearchResults = ui.isSearching
        }
    }

    private func startNewPlaylist() {
        newPlaylistName = playlists.uniqueName("New Playlist")
        showingNewPlaylist = true
    }

    private var upNextMessage: String {
        let count = upNextPaths.count
        let left = upNextLeftOut
        var message = count == 1 ? "1 song." : "\(count.formatted()) songs, in the order they'll play."
        if left > 0 {
            message += left == 1 ? " 1 song that isn't in your library is left out." : " \(left.formatted()) songs that aren't in your library are left out."
        }
        return message
    }

    private var showingReport: Binding<Bool> {
        Binding(get: { ui.importReport != nil }, set: { if !$0 { ui.importReport = nil } })
    }

    private var renaming: Binding<Bool> {
        Binding(get: { ui.renamingPlaylist != nil }, set: { if !$0 { ui.renamingPlaylist = nil } })
    }

    private var deleting: Binding<Bool> {
        Binding(get: { ui.deletingPlaylist != nil }, set: { if !$0 { ui.deletingPlaylist = nil } })
    }

    private var deleteTitle: String {
        let name = ui.deletingPlaylist.flatMap { playlists.playlist(id: $0)?.name } ?? "this playlist"
        return "Delete “\(name)”?"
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
                // Up to the window's top edge, where Gallery has its tabs.
                .ignoresSafeArea()
            VStack(spacing: 14) {
                BrandLogo(size: 72)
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
    private var resizes: NSObjectProtocol?

    /// Call when another look is picked. While the new look's views go into the window, macOS can
    /// shrink it to a strip (seen when a song plays). This puts its size back.
    func keepSize() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let frame = window.frame
        stopKeeping()
        resizes = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let window = self?.window, window.frame.height < frame.height, !window.inLiveResize else { return }
                // Not in the middle of the layout that made it small.
                DispatchQueue.main.async {
                    window.setFrame(frame, display: true)
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.stopKeeping()
        }
    }

    private func stopKeeping() {
        if let resizes {
            NotificationCenter.default.removeObserver(resizes)
        }
        resizes = nil
    }
}


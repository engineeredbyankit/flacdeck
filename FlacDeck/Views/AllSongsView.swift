import AppKit
import SwiftUI

/// Every song in one sortable table (an AppKit table, for smooth scrolling).
struct AllSongsView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(PlaylistModel.self) private var playlists
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "All Songs", subtitle: Self.summary(library.tracks)) {
                PlayShuffleButtons(tracks: library.tracks, context: .allSongs)
            }
            .pageEdges()
            SongTableView(
                tracks: library.tracks,
                version: library.tracksVersion,
                currentPath: player.currentTrack?.path,
                isPlaying: player.isPlaying,
                look: SongTableLook(dark: scheme == .dark, glass: settings.isGlass),
                revealRequest: ui.revealCurrentRequest,
                revealOnOpen: ui.revealIsFresh,
                dropsFolderWhenNarrow: settings.look == .studio,
                onPlay: { rows, index in
                    player.play(rows, startAt: index, context: .allSongs)
                },
                makeMenu: menuItems(for:)
            )
            .padding(.horizontal, settings.look.page.listEdge ?? settings.look.page.side - 12)
        }
        .playerBarInset()
        .navigationTitle("All Songs")
    }

    /// The right-click menu after "Play".
    private func menuItems(for tracks: [Track]) -> [NSMenuItem] {
        let player = player
        let playlists = playlists
        var items: [NSMenuItem] = [
            ClosureMenuItem(title: "Play Next") { player.playNext(tracks) },
            ClosureMenuItem(title: "Add to Queue") { player.addToQueue(tracks) },
        ]
        let add = NSMenuItem(title: "Add to Playlist", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for playlist in playlists.playlists {
            let id = playlist.id
            submenu.addItem(ClosureMenuItem(title: playlist.name) {
                playlists.add(paths: tracks.map(\.path), to: id)
            })
        }
        if !playlists.playlists.isEmpty {
            submenu.addItem(.separator())
        }
        submenu.addItem(ClosureMenuItem(title: "New Playlist") {
            playlists.create(named: "New Playlist", paths: tracks.map(\.path))
        })
        add.submenu = submenu
        items.append(add)
        if tracks.count == 1, let track = tracks.first {
            let ui = ui
            items.append(.separator())
            if let album = library.album(of: track) {
                items.append(ClosureMenuItem(title: "Go to Album") { ui.open(album: album.id) })
            }
            if let name = Catalog.artistNames(of: track).first {
                items.append(ClosureMenuItem(title: "Go to Artist") { ui.open(artist: Catalog.artistID(name)) })
            }
            items.append(ClosureMenuItem(title: "Go to Folder") { ui.open(folder: track.folder) })
        }
        items.append(.separator())
        items.append(ClosureMenuItem(title: "Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting(tracks.map(\.url))
        })
        items.append(ClosureMenuItem(title: "Copy File Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tracks.map(\.filePath).joined(separator: "\n"), forType: .string)
        })
        return items
    }

    /// "478 songs, 32 h 14 min", like a playlist's header.
    static func summary(_ tracks: [Track]) -> String {
        summary(count: tracks.count, duration: tracks.reduce(0) { $0 + $1.duration })
    }

    static func summary(count: Int, duration: Double) -> String {
        let songs = count == 1 ? "1 song" : "\(count.formatted()) songs"
        return count == 0 ? songs : "\(songs), \(HomeView.duration(duration))"
    }
}

/// Search results across title, artist, album, genre, file and folder names.
struct SearchResultsView: View {
    let query: String
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @State private var selection = Set<Int64>()

    var body: some View {
        let results = library.search(query)
        VStack(alignment: .leading, spacing: 10) {
            PageHeader(title: "Search", subtitle: results.count == 1 ? "1 song" : "\(results.count.formatted()) songs") {
                PlayShuffleButtons(tracks: results, context: .search)
            }
            .pageEdges()
            if results.isEmpty {
                ContentUnavailableView.search(text: query)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selection) {
                    ForEach(results) { track in
                        SongRow(track: track, showsAlbum: true)
                            .tag(track.id)
                            .rowHighlight(track.id, in: $selection)
                    }
                }
                .clearScrollBackground()
                .fadesAtTop()
                .padding(.horizontal, settings.look.page.listEdge ?? 12)
                .contextMenu(forSelectionType: Int64.self) { ids in
                    Button(ids.count > 1 ? "Play \(ids.count) Songs" : "Play") {
                        play(ids, in: results)
                    }
                    SongMenu(tracks: results.filter { ids.contains($0.id) })
                } primaryAction: { ids in
                    play(ids, in: results)
                }
            }
        }
        .playerBarInset()
        .navigationTitle("Search")
    }

    private func play(_ ids: Set<Int64>, in results: [Track]) {
        player.play(results, chosen: { ids.contains($0.id) }, context: .search)
    }
}

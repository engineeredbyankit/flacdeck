import SwiftUI

/// Home in the Studio look: the playlists as wide tiles, places to jump back into, what was
/// played and what's new.
struct StudioHome: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(ListeningHistory.self) private var history
    @Environment(PlaylistModel.self) private var playlists
    @Environment(FavoritesModel.self) private var favorites
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme
    @State private var recentlyAdded: [Track] = []
    /// The page's width between its edges.
    @State private var width: CGFloat = 732

    private let spacing: CGFloat = 16

    private var content: HomeContent {
        HomeContent(library: library, playlists: playlists, favorites: favorites)
    }

    var body: some View {
        let summary = history.summary
        let shown = shownPlaylists(summary)
        // One row of covers, as many as fit: six in a window of the usual size, five in a small one.
        let columns = min(max(Int((width + spacing) / (99 + spacing)), 4), 8)
        let places = places(summary, without: shown, limit: columns)
        let recent = content.recent(summary, limit: 5)
        let most = content.mostPlayed(summary, limit: 5)
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 18) {
                    // On top of each other, so the title is as high as on every other page.
                    ZStack(alignment: .topTrailing) {
                        PageHeader(title: "Home", subtitle: content.libraryLine)
                        if summary.weekSeconds > 0 {
                            WeekSummary(summary: summary)
                                .fixedSize()
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 10) {
                        tiles(shown)
                    }
                }

                if summary.totalPlays == 0 && summary.recent.isEmpty {
                    emptyHistory
                }

                if !places.isEmpty {
                    section("Jump back in") {
                        row(columns) {
                            ForEach(places) { place in
                                PlaceTile(place: place)
                            }
                        }
                    }
                }

                if !recent.isEmpty || !most.isEmpty {
                    HStack(alignment: .top, spacing: 32) {
                        if !recent.isEmpty {
                            StudioSongList(title: "Recently played", tracks: recent.map(\.track),
                                           notes: recent.map { HomeView.ago($0.playedAt) })
                        }
                        if !most.isEmpty {
                            StudioSongList(title: "Most played", tracks: most.map(\.track),
                                           notes: most.map { $0.count == 1 ? "1 play" : "\($0.count) plays" })
                        }
                    }
                }

                if !recentlyAdded.isEmpty {
                    let added = Array(recentlyAdded.prefix(columns))
                    section("Recently added") {
                        row(columns) {
                            ForEach(Array(added.enumerated()), id: \.element.id) { index, track in
                                StudioSongTile(track: track) {
                                    player.play(added, startAt: index, shuffled: false, context: .home)
                                }
                            }
                        }
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .pageEdges()
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clearScrollBackground()
        .playerBarInset()
        .navigationTitle("Home")
        .task(id: library.tracksVersion) {
            recentlyAdded = await library.recentlyAdded(limit: 8)
        }
    }

    // MARK: Playlists

    /// Six playlists: the ones played last, then the others in their order.
    private func shownPlaylists(_ summary: ListeningSummary) -> [Playlist] {
        var result: [Playlist] = []
        for item in summary.contexts {
            if case .playlist(let id) = item.context, let playlist = playlists.playlist(id: id),
               !result.contains(where: { $0.id == id }) {
                result.append(playlist)
            }
        }
        result += playlists.playlists.filter { playlist in !result.contains { $0.id == playlist.id } }
        return Array(result.prefix(6))
    }

    /// With one playlist or none, All Songs and Favorites are there too, so the top of the page
    /// always has something to play. New Playlist fills an empty place.
    @ViewBuilder
    private func tiles(_ shown: [Playlist]) -> some View {
        let addsLibrary = shown.count < 2 && !library.tracks.isEmpty
        let addsFavorites = addsLibrary && !favorites.paths.isEmpty
        let count = shown.count + (addsLibrary ? 1 : 0) + (addsFavorites ? 1 : 0)
        ForEach(shown) { playlist in
            let tracks = playlists.tracks(in: playlist.id, library: library)
            StudioWideTile(title: playlist.name, detail: songs(tracks.count), context: .playlist(playlist.id)) {
                ui.sidebar = .playlist(playlist.id)
            } play: {
                player.play(tracks, startAt: 0, shuffled: false, context: .playlist(playlist.id))
            } cover: { side in
                PlaylistCover(tracks: tracks, side: side, cornerRadius: 0)
            }
            .contextMenu {
                PlaylistMenu(id: playlist.id)
            }
        }
        if addsLibrary {
            StudioWideTile(title: "All Songs", detail: songs(library.tracks.count), context: .allSongs) {
                ui.sidebar = .allSongs
            } play: {
                player.play(library.tracks, startAt: 0, shuffled: false, context: .allSongs)
            } cover: { side in
                PlaylistCover(tracks: Array(library.tracks.prefix(40)), side: side, cornerRadius: 0)
            }
        }
        if addsFavorites {
            let tracks = favorites.tracks(library: library)
            StudioWideTile(title: "Favorites", detail: songs(tracks.count), context: .favorites) {
                ui.sidebar = .favorites
            } play: {
                player.play(tracks, startAt: 0, shuffled: false, context: .favorites)
            } cover: { side in
                symbol("heart.fill", side: side)
            }
        }
        if !library.tracks.isEmpty, shown.isEmpty || !count.isMultiple(of: 2) {
            StudioWideTile(title: "New Playlist", detail: "Songs you pick, in your order") {
                ui.newPlaylistRequest += 1
            } cover: { side in
                symbol("plus", side: side)
            }
        }
    }

    private func symbol(_ name: String, side: CGFloat) -> some View {
        Image(systemName: name)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(Palette(scheme).secondaryText)
            .frame(width: side, height: side)
            .background(Palette(scheme).field)
    }

    private func songs(_ count: Int) -> String {
        count == 1 ? "1 song" : "\(count.formatted()) songs"
    }

    // MARK: The rest

    /// Where music was played from lately, but for the playlists that are tiles above already
    /// (and folders with the name of one: they look the same).
    private func places(_ summary: ListeningSummary, without shown: [Playlist], limit: Int) -> [Place] {
        let names = Set(shown.map(\.name))
        return Array(content.places(summary, limit: 30).filter { place in
            switch place {
            case .playlist(let playlist): !names.contains(playlist.name)
            case .folder(let folder): !names.contains(folder.name)
            default: true
            }
        }.prefix(limit))
    }

    private var emptyHistory: some View {
        VStack(alignment: .leading, spacing: 6) {
            StudioSectionTitle("Your listening shows up here")
            Text("Play something from Folders, Albums, All Songs or a playlist. Recently played, most played and this week's listening fill in as you go.")
                .font(.system(size: 13))
                .foregroundStyle(Palette(scheme).secondaryText)
                .frame(maxWidth: 520, alignment: .leading)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            StudioSectionTitle(title)
            content()
        }
    }

    private func row<Content: View>(_ columns: Int, @ViewBuilder content: () -> Content) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: columns),
                  alignment: .leading) {
            content()
        }
    }
}

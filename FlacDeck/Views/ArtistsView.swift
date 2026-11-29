import SwiftUI

/// Everyone in the songs' artist tags, A to Z. Clicking one opens their albums and songs.
struct ArtistsView: View {
    @Environment(UIState.self) private var ui
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var ui = ui
        NavigationStack(path: $ui.artistPages) {
            ArtistList(open: { ui.artistPages.append($0.id) })
                .navigationDestination(for: String.self) { id in
                    if id.hasPrefix("album:") {
                        // An album opened from an artist's page.
                        AlbumDetailView(albumID: String(id.dropFirst("album:".count)), backTitle: artistName(before: id))
                    } else {
                        ArtistDetailView(artistID: id, openAlbum: { ui.artistPages.append("album:" + $0.id) })
                    }
                }
        }
        .onChange(of: ui.artistToOpen) {
            openRequested()
        }
        .onAppear {
            openRequested()
        }
    }

    private func openRequested() {
        guard let id = ui.artistToOpen else { return }
        ui.artistToOpen = nil
        ui.artistPages = [id]
    }

    /// The artist whose page an album was opened from, for the album's Back button.
    private func artistName(before page: String) -> String {
        guard let at = ui.artistPages.firstIndex(of: page), at > 0,
              let artist = library.artist(id: ui.artistPages[at - 1]) else { return "Artists" }
        return artist.name
    }
}

struct ArtistList: View {
    let open: (Artist) -> Void
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    /// Kept while an artist is open, so Back returns to the same search.
    @State private var query = ""

    var body: some View {
        let all = library.artists
        let terms = TextFilter.terms(query)
        let artists = terms.isEmpty ? all : all.filter { TextFilter.matches($0.name, terms) }
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Artists",
                       subtitle: TextFilter.count(shown: artists.count, total: all.count, filtering: !terms.isEmpty,
                                                  one: "artist", many: "artists")) {
                if !all.isEmpty {
                    FilterField(prompt: "Search artists", text: $query)
                }
            }
            .padding(.horizontal, 40)
            if all.isEmpty {
                ContentUnavailableView("No artists yet", systemImage: "music.mic",
                                       description: Text("Songs show up here by artist once their tags name one."))
                    .frame(maxHeight: .infinity)
            } else if artists.isEmpty {
                ContentUnavailableView.search(text: query)
                    .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(artists) { artist in
                        Button {
                            open(artist)
                        } label: {
                            ArtistRow(artist: artist)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            let tracks = library.tracks(ids: artist.trackIDs)
                            Button("Play") {
                                player.play(tracks, startAt: 0, shuffled: false, context: .artist(artist.id))
                            }
                            Button("Shuffle") {
                                player.shufflePlay(tracks, context: .artist(artist.id))
                            }
                            Divider()
                            SongMenu(tracks: tracks)
                        }
                    }
                }
                .clearScrollBackground()
                .padding(.horizontal, 20)
            }
        }
        .playerBarInset()
        .navigationTitle("Artists")
    }
}

/// A round picture (a cover from one of their songs), the name and how much is theirs.
struct ArtistRow: View {
    let artist: Artist
    @Environment(LibraryModel.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 12) {
            ArtworkView(track: artist.coverTrackID.flatMap { library.track(id: $0) }, size: 38, cornerRadius: 19)
            Text(artist.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.text)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(ArtistDetailView.counts(artist))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(palette.secondaryText)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.secondaryText.opacity(0.7))
        }
        .frame(height: 46)
        .contentShape(Rectangle())
    }
}

/// One artist: their albums as covers, then every song of theirs.
struct ArtistDetailView: View {
    let artistID: String
    let openAlbum: (Album) -> Void
    @Environment(LibraryModel.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var selection = Set<Int64>()

    var body: some View {
        if let artist = library.artist(id: artistID) {
            let tracks = library.tracks(ids: artist.trackIDs)
            let albums = artist.albumIDs.compactMap { library.album(id: $0) }
            let palette = Palette(scheme, glass: settings.isGlass)
            VStack(alignment: .leading, spacing: 16) {
                BackButton(title: "Artists")
                    .padding(.horizontal, 40)
                HStack(alignment: .center, spacing: 20) {
                    ArtworkView(track: artist.coverTrackID.flatMap { library.track(id: $0) }, size: 96, cornerRadius: 48)
                        .tileShadow(scheme)
                    PageHeader(title: artist.name, subtitle: Self.counts(artist)) {
                        PlayShuffleButtons(tracks: tracks, context: .artist(artist.id))
                    }
                }
                .padding(.horizontal, 40)
                if !albums.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Albums")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(palette.text)
                            .padding(.horizontal, 40)
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 18) {
                                ForEach(albums) { album in
                                    AlbumTile(album: album, open: openAlbum)
                                        .frame(width: 132)
                                }
                            }
                            .padding(.horizontal, 40)
                            .padding(.vertical, 4)
                        }
                        .scrollIndicators(.hidden)
                        .frame(height: 190)
                    }
                }
                Text("Songs")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 40)
                SongList(tracks: tracks, context: .artist(artist.id), showsAlbum: true, selection: $selection)
            }
            .playerBarInset()
            .navigationTitle(artist.name)
            .navigationBarBackButtonHidden(true)
        } else {
            ContentUnavailableView("Artist not found", systemImage: "music.mic",
                                   description: Text("Their songs may have moved or changed their tags."))
        }
    }

    /// "12 songs, 3 albums"
    static func counts(_ artist: Artist) -> String {
        let songs = artist.trackIDs.count == 1 ? "1 song" : "\(artist.trackIDs.count.formatted()) songs"
        switch artist.albumIDs.count {
        case 0: return songs
        case 1: return songs + ", 1 album"
        default: return songs + ", \(artist.albumIDs.count) albums"
        }
    }
}

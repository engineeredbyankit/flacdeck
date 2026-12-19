import SwiftUI

nonisolated enum AlbumSort: String, CaseIterable, Sendable {
    case title
    case artist
    case year
}

/// Every album as a cover or in a list. Clicking one opens its songs.
struct AlbumsView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui

    var body: some View {
        @Bindable var ui = ui
        NavigationStack(path: $ui.albumPages) {
            AllAlbums(open: { ui.albumPages.append($0.id) })
                .navigationDestination(for: String.self) { id in
                    AlbumDetailView(albumID: id)
                }
        }
        .onChange(of: ui.albumToOpen) {
            openRequested()
        }
        .onAppear {
            openRequested()
        }
    }

    private func openRequested() {
        guard let id = ui.albumToOpen else { return }
        ui.albumToOpen = nil
        ui.albumPages = [id]
    }
}

struct AllAlbums: View {
    let open: (Album) -> Void
    @Environment(LibraryModel.self) private var library
    @AppStorage("albumSort") private var sort = AlbumSort.title
    /// Kept while an album is open, so Back returns to the same search.
    @State private var query = ""

    var body: some View {
        let all = library.albums
        let terms = TextFilter.terms(query)
        let albums = sorted(terms.isEmpty ? all : all.filter { TextFilter.matches($0.title + " " + $0.artist, terms) })
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Albums",
                       subtitle: TextFilter.count(shown: albums.count, total: all.count, filtering: !terms.isEmpty,
                                                  one: "album", many: "albums")) {
                // In a narrow window the order is in a menu.
                ViewThatFits(in: .horizontal) {
                    controls(hasAlbums: !all.isEmpty) {
                        SegmentedChoice(selection: $sort, options: [
                            ChoiceOption(value: AlbumSort.title, title: "Title", help: "Sort by album title"),
                            ChoiceOption(value: AlbumSort.artist, title: "Artist", help: "Sort by artist"),
                            ChoiceOption(value: AlbumSort.year, title: "Year", help: "Newest first"),
                        ])
                        .fixedSize()
                    }
                    controls(hasAlbums: !all.isEmpty) {
                        Menu {
                            Picker("Sort by", selection: $sort) {
                                Text("Title").tag(AlbumSort.title)
                                Text("Artist").tag(AlbumSort.artist)
                                Text("Year, Newest First").tag(AlbumSort.year)
                            }
                            .pickerStyle(.inline)
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                                .frame(width: 30, height: 30)
                        }
                        .menuStyle(.button)
                        .modifier(PageButtonLook())
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Sort by title, artist or year")
                    }
                }
            }
            .pageEdges()
            if all.isEmpty {
                ContentUnavailableView("No albums yet", systemImage: "square.stack",
                                       description: Text("Songs show up here by album once their tags name one."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if albums.isEmpty {
                ContentUnavailableView.search(text: query)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TilesOrRows(page: .albums, items: albums) { album in
                    AlbumTile(album: album, open: open)
                } row: { album in
                    AlbumRow(album: album, open: open)
                }
            }
        }
        .playerBarInset()
        .navigationTitle("Albums")
    }

    private func controls(hasAlbums: Bool, @ViewBuilder order: () -> some View) -> some View {
        HStack(spacing: 12) {
            if hasAlbums {
                FilterField(prompt: "Search albums", text: $query)
            }
            order()
            if hasAlbums {
                LayoutToggle(page: .albums)
            }
        }
    }

    private func sorted(_ albums: [Album]) -> [Album] {
        switch sort {
        case .title:
            return albums
        case .artist:
            return albums.sorted {
                let order = $0.artist.localizedStandardCompare($1.artist)
                return order == .orderedSame
                    ? $0.title.localizedStandardCompare($1.title) == .orderedAscending
                    : order == .orderedAscending
            }
        case .year:
            return albums.sorted { ($0.year ?? 0) > ($1.year ?? 0) }
        }
    }
}

/// An album's cover with its title and artist. Right-click to play it.
struct AlbumTile: View {
    let album: Album
    let open: (Album) -> Void
    @Environment(LibraryModel.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        Button {
            open(album)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                GeometryReader { geometry in
                    ArtworkView(track: album.coverTrackID.flatMap { library.track(id: $0) },
                                size: geometry.size.width, cornerRadius: settings.look.page.coverRadius)
                }
                .aspectRatio(1, contentMode: .fit)
                .tileShadow(scheme)
                VStack(alignment: .leading, spacing: 1) {
                    Text(album.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Text(album.artist)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(album.year.map { "\(album.title), \($0)" } ?? album.title)
        .contextMenu {
            AlbumMenu(album: album)
        }
    }
}

/// The same as a row, with the year and how long it is.
private struct AlbumRow: View {
    let album: Album
    let open: (Album) -> Void
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Button {
            open(album)
        } label: {
            PageRow(title: album.title, subtitle: album.artist, year: album.year,
                    detail: AllSongsView.summary(count: album.trackIDs.count, duration: album.duration)) {
                ArtworkView(track: album.coverTrackID.flatMap { library.track(id: $0) }, size: 38, cornerRadius: 6)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            AlbumMenu(album: album)
        }
    }
}

/// An album's right-click menu.
private struct AlbumMenu: View {
    let album: Album
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player

    var body: some View {
        let tracks = library.tracks(ids: album.trackIDs)
        Button("Play") {
            player.play(tracks, startAt: 0, shuffled: false, context: .album(album.id))
        }
        Button("Shuffle") {
            player.shufflePlay(tracks, context: .album(album.id))
        }
        Divider()
        SongMenu(tracks: tracks)
    }
}

/// One album: big cover and details, then its songs in disc and track order.
struct AlbumDetailView: View {
    let albumID: String
    /// Where its Back button goes: Albums, or the artist it was opened from.
    var backTitle = "Albums"
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme
    @State private var selection = Set<Int64>()

    var body: some View {
        if let album = library.album(id: albumID) {
            let tracks = library.tracks(ids: album.trackIDs)
            VStack(alignment: .leading, spacing: 8) {
                BackButton(title: backTitle)
                    .pageEdges()
                SongList(tracks: tracks, context: .album(album.id), numbered: true, selection: $selection) {
                    header(album, tracks: tracks)
                }
            }
            .playerBarInset()
            .navigationTitle(album.title)
            .navigationBarBackButtonHidden(true)
        } else {
            ContentUnavailableView("Album not found", systemImage: "square.stack",
                                   description: Text("Its songs may have moved or changed their tags."))
        }
    }

    /// The cover, the names and the buttons.
    private func header(_ album: Album, tracks: [Track]) -> some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        return HStack(alignment: .bottom, spacing: 24) {
            ArtworkView(track: album.coverTrackID.flatMap { library.track(id: $0) }, size: 168, cornerRadius: 12)
                .tileShadow(scheme)
            VStack(alignment: .leading, spacing: 4) {
                Text(album.title)
                    .font(.system(size: settings.look.page.titleSize, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                let artistID = Catalog.names(in: album.artist).first.map(Catalog.artistID)
                Button {
                    if let artistID {
                        ui.open(artist: artistID)
                    }
                } label: {
                    Text(album.artist)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.tint)
                }
                .buttonStyle(.plain)
                .disabled(artistID.flatMap { library.artist(id: $0) } == nil)
                .help("Go to the artist")
                Text(details(album, count: tracks.count))
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryText)
                HStack(spacing: 10) {
                    if let format = album.format {
                        FormatChip(text: format)
                    }
                    PlayShuffleButtons(tracks: tracks, context: .album(album.id))
                }
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 14)
    }

    private func details(_ album: Album, count: Int) -> String {
        var parts: [String] = []
        if let year = album.year {
            parts.append(String(year))
        }
        parts.append(count == 1 ? "1 song" : "\(count) songs")
        parts.append(HomeView.duration(album.duration))
        return parts.joined(separator: ", ")
    }
}

/// Songs in a list under the page's header, which scrolls with them, so a small window has room for
/// the songs too. Double-click plays the list from that song; right-click for more.
struct SongList<Header: View>: View {
    let tracks: [Track]
    let context: PlayContext
    var numbered = false
    var showsAlbum = false
    @Binding var selection: Set<Int64>
    @ViewBuilder var header: () -> Header
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    var body: some View {
        List(selection: $selection) {
            header()
                .selectionDisabled()
                .listRowSeparator(.hidden)
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                SongRow(track: track, number: numbered ? (track.trackNumber ?? index + 1) : nil, showsAlbum: showsAlbum)
                    .tag(track.id)
                    .rowHighlight(track.id, in: $selection)
            }
        }
        .clearScrollBackground()
        .fadesAtTop()
        .padding(.horizontal, settings.look.page.listEdge ?? 12)
        .contextMenu(forSelectionType: Int64.self) { ids in
            Button(ids.count > 1 ? "Play \(ids.count) Songs" : "Play") {
                play(ids)
            }
            SongMenu(tracks: tracks.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            play(ids)
        }
    }

    private func play(_ ids: Set<Int64>) {
        player.play(tracks, chosen: { ids.contains($0.id) }, context: context)
    }
}

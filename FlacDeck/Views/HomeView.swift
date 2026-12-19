import SwiftUI

/// What you've been listening to: this week, places to jump back into, recent and most
/// played songs, and what's new in the library. Each look has its own.
struct HomeView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        switch settings.look {
        case .glass: GlassHome()
        case .gallery: GalleryHome()
        case .studio: StudioHome()
        }
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    static func ago(_ timestamp: Double) -> String {
        let seconds = Date().timeIntervalSince1970 - timestamp
        if seconds < 90 { return "Just now" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) min ago" }
        let date = Date(timeIntervalSince1970: timestamp)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        // Calendar days, not 24-hour blocks: late Monday seen early Wednesday is 2 days ago.
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 2
        if days < 7 { return "\(days) days ago" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

/// What Home shows, worked out from the library and the listening history, for every look.
struct HomeContent {
    let library: LibraryModel
    let playlists: PlaylistModel
    let favorites: FavoritesModel

    /// "477 songs in 10 folders"
    var libraryLine: String {
        let missing = library.musicFolders.filter { !$0.isAvailable }
        if library.tracks.isEmpty {
            if !missing.isEmpty && missing.count == library.musicFolders.count {
                return missing.count == 1
                    ? "“\(missing[0].name)” isn't connected. Your music comes back when you connect it."
                    : "Your music folders aren't connected. Your music comes back when you connect them."
            }
            return library.isLoaded ? "Your music shows up here once FlacDeck finds it." : "Loading your library…"
        }
        let songs = library.tracks.count == 1 ? "1 song" : "\(library.tracks.count.formatted()) songs"
        if library.musicFolders.count > 1 {
            var line = "\(songs) in \(library.musicFolders.count) music folders"
            if !missing.isEmpty {
                line += missing.count == 1 ? ", 1 not connected" : ", \(missing.count) not connected"
            }
            return line
        }
        let folders = library.root?.children.count ?? 0
        if folders > 1 {
            return "\(songs) in \(folders) folders"
        }
        return songs
    }

    /// The places to jump back into, newest first. Two contexts can be the same place (the music folder
    /// and All Songs), so repeats are skipped before counting.
    func places(_ summary: ListeningSummary, limit: Int = 6) -> [Place] {
        var places: [Place] = []
        var seen = Set<String>()
        for item in summary.contexts {
            var place: Place?
            switch item.context {
            case .folder(let path):
                if let folder = library.folder(at: path), folder !== library.root {
                    // A folder on a drive that isn't connected has nothing to show right now.
                    if folder.totalCount > 0 {
                        place = .folder(folder)
                    }
                } else if let root = library.root, root.path == path {
                    place = .allSongs
                }
            case .playlist(let id):
                if let playlist = playlists.playlist(id: id) {
                    place = .playlist(playlist)
                }
            case .album(let id):
                if let album = library.album(id: id) {
                    place = .album(album)
                }
            case .artist(let id):
                if let artist = library.artist(id: id) {
                    place = .artist(artist)
                }
            case .allSongs:
                place = .allSongs
            case .favorites:
                if !favorites.paths.isEmpty {
                    place = .favorites
                }
            case .search, .home:
                place = nil
            }
            // A playlist and the folder it was made from look the same: only the newer one shows.
            if let place, seen.insert(place.id).inserted, seen.insert("title:" + title(of: place)).inserted {
                places.append(place)
                if places.count == limit { break }
            }
        }
        return places
    }

    private func title(of place: Place) -> String {
        switch place {
        case .folder(let folder): folder.name
        case .playlist(let playlist): playlist.name
        case .album(let album): album.title
        case .artist(let artist): artist.name
        case .allSongs: "All Songs"
        case .favorites: "Favorites"
        }
    }

    /// The songs played last, newest first, with when. Songs on a drive that isn't connected
    /// are left out until it's back.
    func recent(_ summary: ListeningSummary, limit: Int) -> [(track: Track, playedAt: Double)] {
        Array(summary.recent.lazy.compactMap { item in
            library.track(path: item.path).flatMap { library.isAvailable($0) ? ($0, item.playedAt) : nil }
        }.prefix(limit))
    }

    /// The songs played most, with how often.
    func mostPlayed(_ summary: ListeningSummary, limit: Int) -> [(track: Track, count: Int)] {
        Array(summary.mostPlayed.lazy.compactMap { item in
            library.track(path: item.path).flatMap { library.isAvailable($0) ? ($0, item.count) : nil }
        }.prefix(limit))
    }
}

/// A folder, a playlist or All Songs, for "Jump back in".
enum Place: Identifiable {
    case folder(FolderNode)
    case playlist(Playlist)
    case album(Album)
    case artist(Artist)
    case allSongs
    case favorites

    var id: String {
        switch self {
        case .folder(let folder): "folder:" + folder.path
        case .playlist(let playlist): "playlist:\(playlist.id)"
        case .album(let album): "album:" + album.id
        case .artist(let artist): "artist:" + artist.id
        case .allSongs: "allSongs"
        case .favorites: "favorites"
        }
    }
}

struct PlaceTile: View {
    let place: Place
    /// Gallery's big tile: this size, with the name on the cover.
    var banner: CGSize?
    @Environment(LibraryModel.self) private var library
    @Environment(PlaylistModel.self) private var playlists
    @Environment(FavoritesModel.self) private var favorites
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        Button {
            open()
        } label: {
            if let banner {
                GalleryBanner(title: title, kind: kind, size: banner) {
                    cover(side: max(banner.width, banner.height))
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { geometry in
                        cover(side: geometry.size.width)
                    }
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(alignment: .topTrailing) {
                        if case .playlist(let playlist) = place {
                            PlayingBadge(context: .playlist(playlist.id))
                        }
                    }
                    .tileShadow(scheme)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        Text(kind)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Play") { play(shuffled: false) }
            Button("Shuffle") { play(shuffled: true) }
        }
        .help("Open \(title)")
    }

    @ViewBuilder
    private func cover(side: CGFloat) -> some View {
        switch place {
        case .folder(let folder):
            FolderCover(folder: folder, side: side, cornerRadius: settings.look.page.coverRadius)
        case .playlist(let playlist):
            PlaylistCover(tracks: playlists.tracks(in: playlist.id, library: library), side: side, cornerRadius: settings.look.page.coverRadius)
        case .album(let album):
            ArtworkView(track: album.coverTrackID.flatMap { library.track(id: $0) }, size: side, cornerRadius: settings.look.page.coverRadius)
        case .artist(let artist):
            PlaylistCover(tracks: library.tracks(ids: Array(artist.trackIDs.prefix(60))), side: side, cornerRadius: settings.look.page.coverRadius)
        case .allSongs:
            PlaylistCover(tracks: Array(library.tracks.prefix(40)), side: side, cornerRadius: settings.look.page.coverRadius)
        case .favorites:
            PlaylistCover(tracks: favorites.tracks(library: library), side: side, cornerRadius: settings.look.page.coverRadius)
        }
    }

    private var title: String {
        switch place {
        case .folder(let folder): folder.name
        case .playlist(let playlist): playlist.name
        case .album(let album): album.title
        case .artist(let artist): artist.name
        case .allSongs: "All Songs"
        case .favorites: "Favorites"
        }
    }

    private var kind: String {
        switch place {
        case .folder: "Folder"
        case .playlist: "Playlist"
        case .album(let album): album.artist
        case .artist: "Artist"
        case .allSongs: "\(library.tracks.count.formatted()) songs"
        case .favorites: favorites.paths.count == 1 ? "1 song" : "\(favorites.paths.count.formatted()) songs"
        }
    }

    private func open() {
        switch place {
        case .folder(let folder):
            ui.open(folder: folder.path)
        case .playlist(let playlist):
            ui.sidebar = .playlist(playlist.id)
        case .album(let album):
            ui.open(album: album.id)
        case .artist(let artist):
            ui.open(artist: artist.id)
        case .allSongs:
            ui.sidebar = .allSongs
        case .favorites:
            ui.sidebar = .favorites
        }
    }

    private func play(shuffled: Bool) {
        let tracks: [Track]
        let context: PlayContext
        switch place {
        case .folder(let folder):
            tracks = library.allSongs(under: folder)
            context = .folder(folder.path)
        case .playlist(let playlist):
            tracks = playlists.tracks(in: playlist.id, library: library)
            context = .playlist(playlist.id)
        case .album(let album):
            tracks = library.tracks(ids: album.trackIDs)
            context = .album(album.id)
        case .artist(let artist):
            tracks = library.tracks(ids: artist.trackIDs)
            context = .artist(artist.id)
        case .allSongs:
            tracks = library.tracks
            context = .allSongs
        case .favorites:
            tracks = favorites.tracks(library: library)
            context = .favorites
        }
        if shuffled {
            player.shufflePlay(tracks, context: context)
        } else {
            player.play(tracks, startAt: 0, shuffled: false, context: context)
        }
    }
}

/// A list of songs on Home. Clicking one plays the list from there.
struct HomeList: View {
    let title: String
    let tracks: [Track]
    let notes: [String]
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(palette.text)
                .padding(.bottom, 6)
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                let isCurrent = player.currentTrack?.path == track.path
                Button {
                    player.play(tracks, startAt: index, shuffled: false, context: .home)
                } label: {
                    HStack(spacing: 10) {
                        ArtworkView(track: track, size: 36, cornerRadius: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(palette.text)
                                .lineLimit(1)
                            Text(track.displayArtist)
                                .font(.system(size: 12))
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if isCurrent {
                            Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.tint)
                        } else if notes.indices.contains(index) {
                            Text(notes[index])
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    .frame(height: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .highlightsOnHover()
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(palette.line)
                        .frame(height: 1)
                }
                .contextMenu {
                    SongMenu(tracks: [track])
                }
            }
        }
    }
}

/// This week's listening time over a bar for each day; today's bar is metal.
struct WeekSummary: View {
    let summary: ListeningSummary
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        let days = summary.days
        let most = max(days.map(\.seconds).max() ?? 0, 60)
        HStack(alignment: .bottom, spacing: 18) {
            VStack(alignment: .trailing, spacing: 0) {
                Text("This week")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                Text(HomeView.duration(summary.weekSeconds))
                    .font(.system(size: 22, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(palette.text)
                if let best = days.max(by: { $0.seconds < $1.seconds }), best.seconds > 0 {
                    Text("Most on \(best.label), \(HomeView.duration(best.seconds))")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }
            }
            HStack(alignment: .bottom, spacing: 7) {
                ForEach(days) { day in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(fill(for: day, palette: palette))
                            .frame(width: 16, height: day.seconds > 0 ? max(6, CGFloat(day.seconds / most) * 64) : 4)
                        Text(String(day.label.prefix(1)))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(day.isToday ? palette.text : palette.secondaryText)
                    }
                    .help("\(day.label): \(HomeView.duration(day.seconds))")
                }
            }
            .frame(height: 82, alignment: .bottom)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(days.map { "\($0.label) \(HomeView.duration($0.seconds))" }.joined(separator: ", "))
        }
    }

    private func fill(for day: DayListening, palette: Palette) -> AnyShapeStyle {
        if day.isToday {
            return AnyShapeStyle(palette.metal)
        }
        return AnyShapeStyle(scheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.16))
    }
}

extension View {
    /// The soft shadow under a cover tile: a faint outline on black, a shadow on silver.
    func tileShadow(_ scheme: ColorScheme) -> some View {
        shadow(color: scheme == .dark ? .white.opacity(0.06) : Color(hex: 0x14161A, opacity: 0.14),
               radius: scheme == .dark ? 0.5 : 8, y: scheme == .dark ? 0 : 6)
    }
}

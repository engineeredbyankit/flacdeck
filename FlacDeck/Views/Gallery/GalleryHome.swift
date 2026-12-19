import SwiftUI

/// Home in the Gallery look: the last song as a big cover next to this week's listening and the
/// newest place, then more places, what was played and what's new.
struct GalleryHome: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(ListeningHistory.self) private var history
    @Environment(PlaylistModel.self) private var playlists
    @Environment(FavoritesModel.self) private var favorites
    @Environment(\.colorScheme) private var scheme
    @State private var recentlyAdded: [Track] = []

    private static let spacing: CGFloat = 16

    private var content: HomeContent {
        HomeContent(library: library, playlists: playlists, favorites: favorites)
    }

    var body: some View {
        let summary = history.summary
        let palette = Palette(scheme)
        GeometryReader { geometry in
            let width = max(geometry.size.width - 2 * PageStyle.gallery.side, 300)
            let columns = min(max(Int((width + Self.spacing) / 136), 4), 8)
            let recent = content.recent(summary, limit: columns < 6 ? columns * 2 : columns)
            let places = content.places(summary, limit: 1 + max(columns, 5))
            let hasHistory = summary.totalPlays > 0 || !summary.recent.isEmpty
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 14) {
                        PageHeader(title: "Home", subtitle: content.libraryLine)
                        if !library.tracks.isEmpty {
                            top(summary, song: player.currentTrack ?? recent.first?.track, place: places.first, width: width)
                        }
                    }
                    if !hasHistory, library.tracks.isEmpty || player.currentTrack != nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(GalleryWelcome.title)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(palette.text)
                            Text(GalleryWelcome.message)
                                .font(.system(size: 13))
                                .foregroundStyle(palette.secondaryText)
                                .frame(maxWidth: 520, alignment: .leading)
                        }
                    }
                    if places.count > 1 {
                        section("Jump back in", columns: columns) {
                            ForEach(places.dropFirst()) { place in
                                PlaceTile(place: place)
                            }
                        }
                    }
                    if !recent.isEmpty {
                        section("Recently played", columns: columns) {
                            ForEach(Array(recent.enumerated()), id: \.element.track.id) { index, item in
                                GallerySongTile(track: item.track, note: HomeView.ago(item.playedAt)) {
                                    player.play(recent.map(\.track), startAt: index, shuffled: false, context: .home)
                                }
                            }
                        }
                    }
                    lists(summary)
                }
                .frame(width: width, alignment: .leading)
                .padding(.horizontal, PageStyle.gallery.side)
                .padding(.bottom, 32)
            }
            .clearScrollBackground()
        }
        .playerBarInset()
        .navigationTitle("Home")
        .task(id: library.tracksVersion) {
            recentlyAdded = await library.recentlyAdded(limit: 8)
        }
    }

    /// The big tile on the left, this week and the newest place on the right. Without those it
    /// takes the whole width.
    private func top(_ summary: ListeningSummary, song: Track?, place: Place?, width: CGFloat) -> some View {
        let height = min(max(width * 0.42, 300), 460)
        let side: CGFloat = width > 760 ? max(286, min(width * 0.32, 400)) : 216
        let showsWeek = summary.weekSeconds > 0
        let showsSide = showsWeek || place != nil
        let weekHeight: CGFloat = place == nil ? height : max(height * 0.40, 136)
        return HStack(alignment: .top, spacing: Self.spacing) {
            Group {
                if let song {
                    GalleryHero(track: song, width: showsSide ? width - side - Self.spacing : width, height: height)
                } else {
                    GalleryWelcome(width: showsSide ? width - side - Self.spacing : width, height: height)
                }
            }
            if showsSide {
                VStack(spacing: Self.spacing) {
                    if showsWeek {
                        GalleryWeek(summary: summary, height: weekHeight)
                    }
                    if let place {
                        GalleryPlaceTile(place: place, width: side,
                                         height: showsWeek ? height - weekHeight - Self.spacing : height)
                    }
                }
                .frame(width: side)
            }
        }
        .frame(height: height)
    }

    private func section<Tiles: View>(_ title: String, columns: Int, @ViewBuilder tiles: () -> Tiles) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Palette(scheme).text)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing, alignment: .top), count: columns),
                      alignment: .leading, spacing: 18) {
                tiles()
            }
        }
    }

    @ViewBuilder
    private func lists(_ summary: ListeningSummary) -> some View {
        let most = content.mostPlayed(summary, limit: 5)
        if !most.isEmpty || !recentlyAdded.isEmpty {
            HStack(alignment: .top, spacing: 28) {
                if !most.isEmpty {
                    HomeList(title: "Most played",
                             tracks: most.map { $0.track },
                             notes: most.map { $0.count == 1 ? "1 play" : "\($0.count) plays" })
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                if !recentlyAdded.isEmpty {
                    HomeList(title: "Recently added", tracks: Array(recentlyAdded.prefix(5)), notes: [])
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
    }
}

/// "Continue listening": the playing or last song with its cover across the tile.
private struct GalleryHero: View {
    let track: Track
    let width: CGFloat
    let height: CGFloat
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui

    var body: some View {
        let isCurrent = player.currentTrack?.path == track.path
        let isPlaying = isCurrent && player.isPlaying
        let titleSize: CGFloat = width > 640 ? 48 : (width > 440 ? 40 : 30)
        GalleryCover(track: track, width: width, height: height)
            .overlay(GalleryScrim(tall: true))
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(isPlaying ? "Now playing" : "Continue listening")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                    Text(track.title)
                        .font(.system(size: titleSize, weight: .heavy))
                        .tracking(-titleSize * 0.025)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    Text(track.displayArtist)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Button {
                            if isCurrent {
                                player.togglePlayPause()
                            } else {
                                player.play([track], startAt: 0, shuffled: false, context: .home)
                            }
                        } label: {
                            Label(isPlaying ? "Pause" : "Resume", systemImage: isPlaying ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(GalleryPillStyle(primary: true, onCover: true))
                        .help(isPlaying ? "Pause" : "Go on with this song")
                        GalleryShuffleAll()
                    }
                    .padding(.top, 10)
                }
                .padding(22)
            }
            .modifier(GalleryTileShape())
            .onTapGesture {
                if isCurrent {
                    ui.showNowPlaying = true
                }
            }
            .contextMenu {
                SongMenu(tracks: [track])
            }
            .accessibilityElement(children: .contain)
    }
}

/// The big tile before anything was played.
private struct GalleryWelcome: View {
    static let title = "Your listening shows up here"
    static let message = "Play something from Folders, Albums, All Songs or a playlist. Recently played, most played and this week's listening fill in as you go."

    let width: CGFloat
    let height: CGFloat
    @Environment(LibraryModel.self) private var library

    var body: some View {
        PlaylistCover(tracks: Array(library.tracks.prefix(40)), side: max(width, height), cornerRadius: 0)
            .frame(width: width, height: height)
            .clipped()
            .overlay(GalleryScrim(tall: true))
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Self.title)
                        .font(.system(size: width > 600 ? 40 : 30, weight: .heavy))
                        .tracking(-0.9)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(Self.message)
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(maxWidth: 520, alignment: .leading)
                    GalleryShuffleAll(primary: true)
                        .padding(.top, 8)
                }
                .padding(22)
            }
            .modifier(GalleryTileShape())
    }
}

private struct GalleryShuffleAll: View {
    var primary = false
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player

    var body: some View {
        Button {
            player.shufflePlay(library.tracks, context: .allSongs)
        } label: {
            Label("Shuffle all", systemImage: "shuffle")
        }
        .buttonStyle(GalleryPillStyle(primary: primary, onCover: true))
        .disabled(library.tracks.isEmpty)
        .help("Play every song in your library in a random order")
    }
}

/// This week's listening time over a bar for each day.
private struct GalleryWeek: View {
    let summary: ListeningSummary
    let height: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        let days = summary.days
        let most = max(days.map(\.seconds).max() ?? 0, 60)
        GeometryReader { geometry in
            let narrow = geometry.size.width < 250
            let barHeight = max(height - (narrow ? 100 : 62), 20)
            let text = VStack(alignment: .leading, spacing: 1) {
                Text("This week")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                Text(HomeView.duration(summary.weekSeconds))
                    .font(.system(size: 21, weight: .heavy))
                    .tracking(-0.4)
                    .monospacedDigit()
                    .foregroundStyle(palette.text)
                if let best = days.max(by: { $0.seconds < $1.seconds }), best.seconds > 0 {
                    Text("Most on \(best.label), \(HomeView.duration(best.seconds))")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            let bars = HStack(alignment: .bottom, spacing: narrow ? 9 : (geometry.size.width > 330 ? 9 : 5)) {
                ForEach(days) { day in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(day.isToday ? palette.on : (scheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.15)))
                            .frame(width: narrow ? 16 : (geometry.size.width > 330 ? 16 : 10), height: day.seconds > 0 ? max(6, CGFloat(day.seconds / most) * barHeight) : 4)
                        Text(String(day.label.prefix(1)))
                            .font(.system(size: 10, weight: .semibold))
                            .fixedSize()
                            .frame(width: 10)
                            .foregroundStyle(day.isToday ? palette.text : palette.secondaryText)
                    }
                    .help("\(day.label): \(HomeView.duration(day.seconds))")
                }
            }
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(days.map { "\($0.label) \(HomeView.duration($0.seconds))" }.joined(separator: ", "))
            Group {
                if narrow {
                    VStack(alignment: .leading, spacing: 0) {
                        text
                        Spacer(minLength: 4)
                        bars
                    }
                } else {
                    HStack(alignment: .bottom, spacing: 8) {
                        text
                        Spacer(minLength: 0)
                        bars
                    }
                }
            }
            .padding(narrow ? 14 : 16)
            .frame(width: geometry.size.width, height: height, alignment: narrow ? .topLeading : .bottomLeading)
        }
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: PageStyle.gallery.coverRadius, style: .continuous).fill(palette.panel))
    }
}

/// A song on Home as a cover. Clicking it plays the list from there.
private struct GallerySongTile: View {
    let track: Track
    let note: String
    let play: () -> Void
    @Environment(PlayerController.self) private var player
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        let isCurrent = player.currentTrack?.path == track.path
        Button(action: play) {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geometry in
                    ArtworkView(track: track, size: geometry.size.width, cornerRadius: PageStyle.gallery.coverRadius)
                }
                .aspectRatio(1, contentMode: .fit)
                .tileShadow(scheme)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                    Text(track.displayArtist)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                    HStack(spacing: 4) {
                        if isCurrent {
                            Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        Text(isCurrent ? (player.isPlaying ? "Playing" : "Paused") : note)
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(palette.secondaryText))
                }
                .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Play \(track.title)")
        .contextMenu {
            SongMenu(tracks: [track])
        }
    }
}

/// Rounds a big tile like the covers, with a thin bright edge on the dark window.
private struct GalleryTileShape: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: PageStyle.gallery.coverRadius, style: .continuous)
        content
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(scheme == .dark ? 0.08 : 0), lineWidth: 1).allowsHitTesting(false))
            .contentShape(shape)
    }
}

/// The newest place to jump back into, as a wide tile with its name on the cover.
private struct GalleryPlaceTile: View {
    let place: Place
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        PlaceTile(place: place, banner: CGSize(width: width, height: height))
    }
}

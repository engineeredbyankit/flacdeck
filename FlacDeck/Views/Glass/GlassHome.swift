import SwiftUI

/// Home in the Liquid Glass look: the last song big at the top with this week's listening beside
/// it, then places to jump back into and the song lists.
struct GlassHome: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(ListeningHistory.self) private var history
    @Environment(PlaylistModel.self) private var playlists
    @Environment(FavoritesModel.self) private var favorites
    @Environment(\.colorScheme) private var scheme
    @State private var recentlyAdded: [Track] = []
    /// The page's width inside its edges.
    @State private var width: CGFloat = 900

    private var content: HomeContent {
        HomeContent(library: library, playlists: playlists, favorites: favorites)
    }

    var body: some View {
        let summary = history.summary
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 20) {
                    PageHeader(title: "Home", subtitle: content.libraryLine)
                    top(summary)
                }

                let places = content.places(summary)
                if !places.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Jump back in")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Palette(scheme, glass: true).text)
                        // Six across, like the six places it shows.
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 80, maximum: 240), spacing: 16, alignment: .top), count: 6),
                                  alignment: .leading, spacing: 18) {
                            ForEach(places) { place in
                                PlaceTile(place: place)
                            }
                        }
                    }
                }

                lists(summary)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .pageEdges()
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .clearScrollBackground()
        .fadesUnderToolbar()
        .playerBarInset()
        .navigationTitle("Home")
        .task(id: library.tracksVersion) {
            recentlyAdded = await library.recentlyAdded(limit: 8)
        }
    }

    /// The song that plays, or the last one, and this week's listening. Before anything was
    /// played, a line about what comes here.
    @ViewBuilder
    private func top(_ summary: ListeningSummary) -> some View {
        let recent = content.recent(summary, limit: 30).map(\.track)
        let track = player.currentTrack ?? recent.first
        let nothingYet = summary.totalPlays == 0 && summary.recent.isEmpty
        // Side by side, or the card under the song where there's no room for both.
        let layout = width < 668 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 24)) : AnyLayout(HStackLayout(alignment: .center, spacing: 24))
        layout {
            if let track {
                GlassHomeSong(track: track, recent: recent, coverSide: width < 760 ? 148 : 188)
            } else if nothingYet {
                welcome
            }
            if summary.weekSeconds > 0 {
                GlassWeekCard(summary: summary)
                    .frame(width: width < 760 ? 242 : 284)
            }
        }
        if track != nil, nothingYet {
            welcome
        }
    }

    private var welcome: some View {
        let palette = Palette(scheme, glass: true)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Your listening shows up here")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(palette.text)
            Text("Play something from Folders, Albums, All Songs or a playlist. Recently played, most played and this week's listening fill in as you go.")
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryText)
                .frame(maxWidth: 520, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if player.currentTrack == nil, !library.tracks.isEmpty {
                ShuffleAllButton()
                    .padding(.top, 10)
            }
        }
    }

    /// Recently played across the page with the other two under it, or all three side by side in
    /// a wide window.
    @ViewBuilder
    private func lists(_ summary: ListeningSummary) -> some View {
        let recent = content.recent(summary, limit: 5)
        let most = content.mostPlayed(summary, limit: 5)
        let recentList = HomeList(title: "Recently played",
                                  tracks: recent.map { $0.track },
                                  notes: recent.map { HomeView.ago($0.playedAt) })
        let others = HStack(alignment: .top, spacing: 36) {
            if !most.isEmpty {
                HomeList(title: "Most played",
                         tracks: most.map { $0.track },
                         notes: most.map { $0.count == 1 ? "1 play" : "\($0.count) plays" })
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            if !recentlyAdded.isEmpty {
                HomeList(title: "Recently added",
                         tracks: Array(recentlyAdded.prefix(5)),
                         notes: [])
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        if width > 1150, !recent.isEmpty {
            HStack(alignment: .top, spacing: 36) {
                recentList
                    .frame(width: (width - 72) / 3, alignment: .topLeading)
                others
            }
        } else {
            if !recent.isEmpty {
                recentList
            }
            others
        }
    }
}

private struct ShuffleAllButton: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player

    var body: some View {
        Button {
            player.shufflePlay(library.tracks, context: .allSongs)
        } label: {
            Label("Shuffle all", systemImage: "shuffle")
        }
        .buttonStyle(GlassActionStyle())
        .disabled(library.tracks.isEmpty)
        .help("Play every song in random order")
    }
}

/// The playing song, or the last one, with its cover big.
private struct GlassHomeSong: View {
    let track: Track
    /// The songs played last. Resume plays them when nothing is in the player yet.
    let recent: [Track]
    let coverSide: CGFloat
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: true)
        HStack(spacing: coverSide > 160 ? 26 : 18) {
            Button {
                open()
            } label: {
                ArtworkView(track: track, size: coverSide, cornerRadius: 14)
                    .overlay {
                        if scheme == .dark {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(.white.opacity(0.10), lineWidth: 1)
                        }
                    }
                    .coverGlow(theme.coverColor(for: scheme), scheme: scheme, radius: 32, y: 16)
            }
            .buttonStyle(.plain)
            .contextMenu {
                SongMenu(tracks: [track])
            }
            .help("Show Now Playing (⇧⌘P)")
            .accessibilityLabel("Show Now Playing")
            VStack(alignment: .leading, spacing: 0) {
                Text(player.isPlaying ? "Now playing" : "Continue listening")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                Text(track.title)
                    .font(.system(size: coverSide > 160 ? 34 : 26, weight: .bold))
                    .tracking(-0.7)
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .padding(.top, 3)
                    .help(track.title)
                Button {
                    if let name = Catalog.artistNames(of: track).first {
                        ui.open(artist: Catalog.artistID(name))
                    }
                } label: {
                    Text(track.displayArtist)
                        .font(.system(size: 15))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("Go to the artist")
                .padding(.top, 3)
                HStack(spacing: 10) {
                    Button {
                        resume()
                    } label: {
                        Label(player.isPlaying ? "Pause" : "Resume", systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                            .contentTransition(.identity)
                    }
                    .buttonStyle(GlassActionStyle(isMain: true))
                    .help(player.isPlaying ? "Pause" : "Play on from here")
                    ShuffleAllButton()
                }
                .padding(.top, coverSide > 160 ? 20 : 14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func open() {
        if player.currentTrack == nil {
            resume()
        }
        ui.showNowPlaying = true
    }

    private func resume() {
        if player.currentTrack == nil {
            player.play(recent, startAt: 0, shuffled: false, context: .home)
        } else {
            player.togglePlayPause()
        }
    }
}

/// This week's listening on brushed silver: the time, the best day, and a bar for each day, with
/// today's in graphite.
private struct GlassWeekCard: View {
    let summary: ListeningSummary

    var body: some View {
        let days = summary.days
        let most = max(days.map(\.seconds).max() ?? 0, 60)
        let ink = Palette(.light, glass: true)
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("This week")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink.secondaryText)
                Text(HomeView.duration(summary.weekSeconds))
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.3)
                    .monospacedDigit()
                    .foregroundStyle(ink.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let best = days.max(by: { $0.seconds < $1.seconds }), best.seconds > 0 {
                    Text("Most on \(best.label),\n\(HomeView.duration(best.seconds))")
                        .font(.system(size: 12))
                        .foregroundStyle(ink.secondaryText)
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(days) { day in
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(day.isToday ? AnyShapeStyle(ink.metal) : AnyShapeStyle(Color.black.opacity(0.22)))
                            .frame(width: 12, height: day.seconds > 0 ? max(6, CGFloat(day.seconds / most) * 72) : 4)
                        Text(String(day.label.prefix(1)))
                            .font(.system(size: 10, weight: day.isToday ? .bold : .semibold))
                            .foregroundStyle(day.isToday ? ink.text : ink.secondaryText)
                            .fixedSize()
                            .frame(width: 12)
                    }
                    .help("\(day.label): \(HomeView.duration(day.seconds))")
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(days.map { "\($0.label) \(HomeView.duration($0.seconds))" }.joined(separator: ", "))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 18)
        .silverCard()
    }
}

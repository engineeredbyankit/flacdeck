import SwiftUI

/// Home in the Liquid Glass look.
struct GlassHome: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(ListeningHistory.self) private var history
    @Environment(PlaylistModel.self) private var playlists
    @Environment(FavoritesModel.self) private var favorites
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var recentlyAdded: [Track] = []

    private var content: HomeContent {
        HomeContent(library: library, playlists: playlists, favorites: favorites)
    }

    var body: some View {
        let summary = history.summary
        let palette = Palette(scheme, glass: settings.isGlass)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                PageHeader(title: "Home", subtitle: content.libraryLine) {
                    if summary.weekSeconds > 0 {
                        WeekSummary(summary: summary)
                    }
                }

                let places = content.places(summary)
                if !places.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Jump back in")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(palette.text)
                        // Six across, like the six places it shows.
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 96, maximum: 240), spacing: 16, alignment: .top), count: 6),
                                  alignment: .leading, spacing: 18) {
                            ForEach(places) { place in
                                PlaceTile(place: place)
                            }
                        }
                    }
                }

                if summary.totalPlays == 0 && summary.recent.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your listening shows up here")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(palette.text)
                        Text("Play something from Folders, Albums, All Songs or a playlist. Recently played, most played and this week's listening fill in as you go.")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.secondaryText)
                            .frame(maxWidth: 520, alignment: .leading)
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 28) {
                        lists(summary)
                    }
                    VStack(alignment: .leading, spacing: 28) {
                        lists(summary)
                    }
                }
            }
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

    @ViewBuilder
    private func lists(_ summary: ListeningSummary) -> some View {
        let recent = content.recent(summary, limit: 5)
        let most = content.mostPlayed(summary, limit: 5)
        if !recent.isEmpty {
            HomeList(title: "Recently played",
                     tracks: recent.map { $0.track },
                     notes: recent.map { HomeView.ago($0.playedAt) })
                .frame(minWidth: 240, idealWidth: 300, maxWidth: .infinity, alignment: .topLeading)
        }
        if !most.isEmpty {
            HomeList(title: "Most played",
                     tracks: most.map { $0.track },
                     notes: most.map { $0.count == 1 ? "1 play" : "\($0.count) plays" })
                .frame(minWidth: 240, idealWidth: 300, maxWidth: .infinity, alignment: .topLeading)
        }
        if !recentlyAdded.isEmpty {
            HomeList(title: "Recently added",
                     tracks: Array(recentlyAdded.prefix(5)),
                     notes: [])
                .frame(minWidth: 240, idealWidth: 300, maxWidth: .infinity, alignment: .topLeading)
        }
    }
}

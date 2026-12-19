import SwiftUI

/// The page for the section that's open, or the search results while there's something in the
/// search field. Every look's shell shows it.
struct PageContent: View {
    @Environment(UIState.self) private var ui

    var body: some View {
        if ui.showsSearchResults {
            SearchResultsView(query: ui.searchText)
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
            case .favorites:
                FavoritesView()
            case .playlists:
                PlaylistsView()
            case .playlist(let id):
                PlaylistView(playlistID: id)
                    .id(id)
            }
        }
    }
}

/// How one look lays out the shared pages (Albums, Artists, Folders, All Songs, Favorites,
/// playlists and search). Home and Now Playing are each look's own, in Views/Glass,
/// Views/Gallery and Views/Studio.
nonisolated struct PageStyle: Sendable {
    /// The big title at the top of a page.
    var titleSize: CGFloat
    /// The free space left and right of a page.
    var side: CGFloat
    /// The free space above the title. The same on every page, so titles don't jump.
    var top: CGFloat
    /// Covers in grids.
    var coverRadius: CGFloat
    var tileMinimum: CGFloat
    var tileMaximum: CGFloat
    var tileSpacing: CGFloat
    var rowSpacing: CGFloat
    /// The free space beside song lists that lines them up with the title: a list adds 16 of its
    /// own. Nil keeps each page's own.
    var listEdge: CGFloat?
    var titleTracking: CGFloat = -0.4

    static let glass = PageStyle(titleSize: 28, side: 40, top: 4, coverRadius: 10,
                                 tileMinimum: 140, tileMaximum: 200, tileSpacing: 20, rowSpacing: 24,
                                 listEdge: 24)
    static let gallery = PageStyle(titleSize: 40, side: 32, top: 16, coverRadius: 12,
                                   tileMinimum: 150, tileMaximum: 240, tileSpacing: 16, rowSpacing: 22,
                                   listEdge: 16, titleTracking: -1.2)
    static let studio = PageStyle(titleSize: 28, side: 28, top: 4, coverRadius: 10,
                                  tileMinimum: 130, tileMaximum: 190, tileSpacing: 18, rowSpacing: 22,
                                  listEdge: 12)
}

extension WindowStyle {
    nonisolated var page: PageStyle {
        switch self {
        case .glass: .glass
        case .gallery: .gallery
        case .studio: .studio
        }
    }
}

/// The free space left and right of a page's parts.
private struct PageEdges: ViewModifier {
    @Environment(AppSettings.self) private var settings

    func body(content: Content) -> some View {
        content.padding(.horizontal, settings.look.page.side)
    }
}

/// The free space above a page's title, and what the look shows around every page: the
/// floating player bar and the toolbar buttons with Liquid Glass. Gallery and Studio have the
/// player and those buttons in their shells, always there.
private struct PageFrame: ViewModifier {
    @Environment(AppSettings.self) private var settings

    func body(content: Content) -> some View {
        let top = settings.look.page.top
        if settings.isGlass {
            content
                .safeAreaPadding(.top, top)
                .modifier(PlayerBarFade())
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    PlayerBar()
                        .frame(maxWidth: 860)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                        .frame(maxWidth: .infinity)
                }
                .hidesToolbarTitle()
                .mainToolbar()
        } else {
            content
                .safeAreaPadding(.top, top)
                .hidesToolbarTitle()
        }
    }
}

/// The page fades out just before the floating player bar. Without it, names and covers shimmer
/// through the glass and peek out around it.
private struct PlayerBarFade: ViewModifier {
    /// How far above the bar it starts, and how far into the bar it goes on.
    private static let above: CGFloat = 26
    private static let into: CGFloat = 14

    func body(content: Content) -> some View {
        content.mask {
            GeometryReader { geometry in
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black.opacity(0.72), location: 0.35),
                        .init(color: .black.opacity(0.22), location: 0.72),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.above + Self.into)
                    Color.clear
                        .frame(height: max(geometry.safeAreaInsets.bottom - Self.into, 0))
                }
                .ignoresSafeArea()
            }
        }
    }
}

extension View {
    /// The look's free space left and right of a page.
    func pageEdges() -> some View {
        modifier(PageEdges())
    }

    /// Every page ends with this (see PageFrame).
    func playerBarInset() -> some View {
        modifier(PageFrame())
    }
}

/// A grid of cover tiles in the look's sizes.
struct TileGrid<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let page = settings.look.page
        LazyVGrid(columns: [GridItem(.adaptive(minimum: page.tileMinimum, maximum: page.tileMaximum), spacing: page.tileSpacing, alignment: .top)],
                  alignment: .leading, spacing: page.rowSpacing) {
            content()
        }
    }
}

/// Grid or list, at the top of a page that has both. Each page remembers its own.
struct LayoutToggle: View {
    let page: LayoutPage
    @Environment(AppSettings.self) private var settings

    var body: some View {
        SegmentedChoice(selection: Binding(get: { settings.layout(of: page) }, set: { settings.setLayout($0, of: page) }), options: [
            ChoiceOption(value: PageLayout.grid, symbol: "square.grid.2x2", help: "Show \(page.rawValue) as a grid of covers"),
            ChoiceOption(value: PageLayout.list, symbol: "list.bullet", help: "Show \(page.rawValue) as a list"),
        ])
    }
}

/// Everything on Albums, Artists or Playlists: tiles in a grid or rows in a list.
struct TilesOrRows<Item: Identifiable, Tile: View, Row: View>: View {
    let page: LayoutPage
    let items: [Item]
    @ViewBuilder let tile: (Item) -> Tile
    @ViewBuilder let row: (Item) -> Row
    @Environment(AppSettings.self) private var settings

    var body: some View {
        switch settings.layout(of: page) {
        case .grid:
            ScrollView {
                TileGrid {
                    ForEach(items) { tile($0) }
                }
                .pageEdges()
                .padding(.bottom, 24)
            }
            .clearScrollBackground()
            .fadesUnderHeader()
        case .list:
            List {
                ForEach(items) { row($0) }
            }
            .clearScrollBackground()
            .fadesAtTop()
            // Lines the covers up with the page title.
            .padding(.horizontal, settings.look.page.listEdge ?? 20)
        }
    }
}

/// A row in such a list, and on Folders: the cover, the name and how much is in it.
struct PageRow<Cover: View>: View {
    let title: String
    /// Under the name: an album's artist.
    var subtitle: String?
    /// An album's year, in a column of its own.
    var year: Int?
    let detail: String
    /// Where the music plays from when it's this, for the speaker.
    var context: PlayContext?
    @ViewBuilder let cover: Cover
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 12) {
            cover
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.text)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if let context, player.context == context, player.currentTrack != nil {
                Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.accent(for: scheme, settings: settings))
                    .accessibilityLabel(player.isPlaying ? "Playing" : "Paused")
            }
            Group {
                if let year {
                    Text(String(year))
                }
                Text(detail)
                    // The years stand under each other.
                    .frame(minWidth: subtitle == nil ? nil : 124, alignment: .trailing)
            }
            .font(.system(size: 12))
            .monospacedDigit()
            .foregroundStyle(palette.secondaryText)
            .lineLimit(1)
            .fixedSize()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.secondaryText.opacity(0.7))
        }
        .frame(height: 46)
        .contentShape(Rectangle())
        .highlightsOnHover()
    }
}

/// FlacDeck's logo inside the app: always the dark one, so it looks the same everywhere.
struct BrandLogo: View {
    var size: CGFloat = 26

    var body: some View {
        Image("BrandIcon")
            .resizable()
            .interpolation(.high)
            .environment(\.colorScheme, .dark)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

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

    static let glass = PageStyle(titleSize: 28, side: 40, top: 4, coverRadius: 10,
                                 tileMinimum: 140, tileMaximum: 200, tileSpacing: 20, rowSpacing: 24,
                                 listEdge: 24)
    static let gallery = PageStyle(titleSize: 36, side: 32, top: 4, coverRadius: 12,
                                   tileMinimum: 150, tileMaximum: 220, tileSpacing: 20, rowSpacing: 24)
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
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let top = settings.look.page.top
        if settings.isGlass {
            content
                .safeAreaPadding(.top, top)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    PlayerBar()
                        .frame(maxWidth: 860)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 16)
                        .frame(maxWidth: .infinity)
                        // The page fades out behind the bar, so nothing peeks out below it.
                        .background {
                            let edge: Color = scheme == .dark ? .black : Color(hex: 0xF4F5F7)
                            LinearGradient(stops: [
                                .init(color: edge.opacity(0), location: 0),
                                .init(color: edge.opacity(0.25), location: 0.4),
                                .init(color: edge.opacity(0.94), location: 0.82),
                            ], startPoint: .top, endPoint: .bottom)
                            .allowsHitTesting(false)
                        }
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

/// FlacDeck's logo inside the app: always the dark one, so it looks the same everywhere (the
/// light one fades on white), with a thin bright edge that lifts it off black.
struct BrandLogo: View {
    var size: CGFloat = 26
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image("BrandIcon")
            .resizable()
            .interpolation(.high)
            .environment(\.colorScheme, .dark)
            .frame(width: size, height: size)
            .overlay {
                if scheme == .dark {
                    RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                        .strokeBorder(.white.opacity(0.28), lineWidth: 0.75)
                }
            }
            .accessibilityHidden(true)
    }
}

import SwiftUI

/// Now Playing in the Gallery look: the large cover with the song and what the output does
/// under it, and large lyrics. The controls and Up Next stay in the panel on the left.
struct GalleryNowPlaying: View {
    let track: Track
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width - 2 * PageStyle.gallery.side
            let height = geometry.size.height - 62
            let gap: CGFloat = width > 760 ? 44 : 28
            VStack(alignment: .leading, spacing: 16) {
                BackButton(title: "Library") {
                    ui.showNowPlaying = false
                }
                if settings.showLyrics {
                    // Room under the cover for the song's lines.
                    let side = max(220, min(height - 190, width * 0.5, 620))
                    HStack(alignment: .top, spacing: gap) {
                        VStack(alignment: .leading, spacing: 20) {
                            LargeArtwork(track: track, side: side)
                            GallerySongDetails(track: track, titleSize: min(max(side * 0.085, 26), 44))
                        }
                        .frame(width: side, alignment: .leading)
                        LyricsPanel(track: track)
                            .environment(\.lyricSize, min(max((width - side) * 0.07, 24), 38))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                } else {
                    let side = max(240, min(height - 30, width * 0.56, 820))
                    HStack(alignment: .center, spacing: gap) {
                        LargeArtwork(track: track, side: side)
                        GallerySongDetails(track: track, titleSize: min(max((width - side) * 0.14, 32), 60))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .padding(.horizontal, PageStyle.gallery.side)
            .padding(.top, PageStyle.gallery.top)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
        }
    }
}

/// The title, artist, album and what the output does with the song.
private struct GallerySongDetails: View {
    let track: Track
    let titleSize: CGFloat
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        VStack(alignment: .leading, spacing: 4) {
            Text(track.title)
                .font(.system(size: titleSize, weight: .heavy))
                .tracking(-titleSize * 0.025)
                .foregroundStyle(palette.text)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .help(track.title)
            Button {
                if let name = Catalog.artistNames(of: track).first {
                    ui.open(artist: Catalog.artistID(name))
                }
            } label: {
                Text(track.displayArtist)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.tint)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .help("Go to the artist")
            Button {
                if let album = library.album(of: track) {
                    ui.open(album: album.id)
                }
            } label: {
                Text(albumLine)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .disabled(library.album(of: track) == nil)
            .help("Go to the album")
            QualityLine(track: track, lines: nil)
                .padding(.top, 8)
        }
        .buttonStyle(GalleryTextButtonStyle())
    }

    private var albumLine: String {
        if let year = track.year, year > 0 {
            return "\(track.displayAlbum), \(year)"
        }
        return track.displayAlbum
    }
}

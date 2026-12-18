import SwiftUI

/// Now Playing in the Gallery look: big cover, controls and quality on the left; lyrics and Up
/// Next on the right.
struct GalleryNowPlaying: View {
    let track: Track
    @Environment(AppSettings.self) private var settings

    var body: some View {
        GeometryReader { geometry in
            let wide = geometry.size.width > 760
            let byHeight = geometry.size.height - 330
            let byWidth = wide ? geometry.size.width * 0.36 : geometry.size.width - 96
            let side = max(200, min(byHeight, byWidth, 440))
            HStack(alignment: .top, spacing: 52) {
                GalleryNowPlayingMain(track: track, coverSide: side)
                    .frame(width: side)
                if wide {
                    VStack(alignment: .leading, spacing: 20) {
                        if settings.showLyrics {
                            LyricsPanel(track: track)
                                .frame(maxHeight: .infinity)
                        }
                        UpNextList(fillsHeight: !settings.showLyrics)
                            .frame(maxHeight: settings.showLyrics ? nil : .infinity, alignment: .top)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(.leading, 48)
            .padding(.trailing, 40)
            .padding(.top, 6)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

struct GalleryNowPlayingMain: View {
    let track: Track
    let coverSide: CGFloat
    @Environment(PlayerController.self) private var player
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var scrubTime: Double?

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        VStack(alignment: .leading, spacing: 0) {
            LargeArtwork(track: track, side: coverSide)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(track.title)
                    .font(.system(size: 26, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                Spacer(minLength: 0)
                HeartButton(track: track, size: 19)
            }
            .padding(.top, 24)
            Button {
                if let name = Catalog.artistNames(of: track).first {
                    ui.open(artist: Catalog.artistID(name))
                }
            } label: {
                Text(track.displayArtist)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.tint)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .help("Go to the artist")
            .padding(.top, 2)
            Button {
                if let album = library.album(of: track) {
                    ui.open(album: album.id)
                }
            } label: {
                Text(albumLine)
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .disabled(library.album(of: track) == nil)
            .help("Go to the album")
            QualityLine(track: track)
                .padding(.top, 14)
            SongProgressBar(height: 4, knob: 14) { time in
                scrubTime = time
            }
            .padding(.top, 18)
            HStack {
                Text(Format.time(scrubTime ?? player.position))
                Spacer()
                Text("-" + Format.time(max(player.duration - (scrubTime ?? player.position), 0)))
            }
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(palette.secondaryText)
            .padding(.top, 2)
            controls(palette)
                .padding(.top, 10)
            HStack(spacing: 10) {
                VolumeBar(knob: 12, wide: true)
                OutputMenu(size: 14)
            }
            .padding(.top, 12)
        }
    }

    private var albumLine: String {
        if let year = track.year, year > 0 {
            return "\(track.displayAlbum), \(year)"
        }
        return track.displayAlbum
    }

    private func controls(_ palette: Palette) -> some View {
        HStack {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(player.shuffle ? palette.on : palette.secondaryText)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .help(player.shuffle ? "Shuffle is on" : "Shuffle is off")
            .accessibilityLabel(player.shuffle ? "Shuffle on" : "Shuffle off")
            Spacer(minLength: 0)
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(palette.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .help("Previous")
            .accessibilityLabel("Previous")
            Spacer(minLength: 0)
            PlayPauseButton(diameter: 66)
            Spacer(minLength: 0)
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(palette.text)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .help("Next")
            .accessibilityLabel("Next")
            Spacer(minLength: 0)
            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(player.repeatMode == .off ? palette.secondaryText : palette.on)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .help("Repeat: \(player.repeatMode.title)")
            .accessibilityLabel("Repeat \(player.repeatMode.title)")
        }
        .buttonStyle(.plain)
    }
}

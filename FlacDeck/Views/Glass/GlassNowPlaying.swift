import SwiftUI

/// Now Playing in the Liquid Glass look: the cover with the controls under it, large lyrics, and
/// Up Next on a silver card. In a wide window all three stand side by side, otherwise the lyrics
/// are above Up Next. Minimized, it's a slim bar under the lyrics in any window.
struct GlassNowPlaying: View {
    let track: Track
    @Environment(AppSettings.self) private var settings
    /// How high the song's name, artist and album are: a long name takes two lines, and the cover
    /// gives up the room, so a long note at the bottom still shows.
    @State private var songHeight: CGFloat = 72

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            // In a low window the song goes beside the cover, so the cover isn't tiny.
            let isLow = height < 600
            let side = isLow ? 148 : max(220, min(height - songHeight - GlassNowPlayingMain.controlsHeight, width * 0.40, 600))
            let column = isLow ? max(310, min(width * 0.40, 400)) : max(side, 290)
            // Without lyrics there's nothing to make room for.
            let isMinimized = settings.showLyrics && settings.upNextMinimized
            let threeColumns = width > 1180 && settings.showLyrics && !isMinimized
            HStack(alignment: .top, spacing: width < 840 ? 32 : 44) {
                // It scrolls only when a long note or title needs more room than there is.
                ScrollView {
                    GlassNowPlayingMain(track: track, coverSide: side, isLow: isLow, songHeight: $songHeight)
                        .frame(width: column)
                        .padding(.bottom, 16)
                }
                .scrollIndicators(.never)
                .scrollBounceBehavior(.basedOnSize)
                // The cover's glow reaches past the column.
                .scrollClipDisabled()
                .frame(width: column)
                // The lyrics stay the same view wherever Up Next is, so they keep their place.
                VStack(alignment: .leading, spacing: threeColumns ? 14 : 18) {
                    if settings.showLyrics {
                        lyrics
                    }
                    // Takes its room from the lyrics, so the controls stay where they are.
                    GlassNotice()
                    if !threeColumns {
                        GlassUpNext(maxHeight: settings.showLyrics ? max(250, min(height * 0.56, 480)) : height - 28, isMinimized: isMinimized)
                            .transition(GlassUpNext.barFade)
                    }
                    if !settings.showLyrics {
                        Spacer(minLength: 0)
                    }
                }
                .padding(.bottom, 24)
                if threeColumns {
                    GlassUpNext(maxHeight: height - 28, isMinimized: false)
                        .frame(width: min(width * 0.28, 440))
                        .transition(GlassUpNext.cardFade)
                }
            }
            .pageEdges()
            .padding(.top, settings.look.page.top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var lyrics: some View {
        LyricsPanel(track: track)
            .environment(\.lyricSize, 26)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct GlassNowPlayingMain: View {
    let track: Track
    let coverSide: CGFloat
    /// The song's name beside the cover, for a low window.
    let isLow: Bool
    @Binding var songHeight: CGFloat
    @Environment(PlayerController.self) private var player
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme
    @State private var scrubTime: Double?

    /// What's under the song's name: the controls, and a note about the sound on two lines, with
    /// two more in the space below.
    static let controlsHeight: CGFloat = 276

    var body: some View {
        let palette = Palette(scheme, glass: true)
        VStack(alignment: .leading, spacing: 0) {
            if isLow {
                HStack(spacing: 18) {
                    LargeArtwork(track: track, side: coverSide)
                    song(palette, size: 19, lines: 3)
                }
                .padding(.bottom, 4)
            } else {
                LargeArtwork(track: track, side: coverSide)
                    .frame(maxWidth: .infinity)
                song(palette, size: 25)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { songHeight = $0 }
                    .padding(.top, 20)
            }
            SongProgressBar(height: 4, knob: 14) { time in
                scrubTime = time
            }
            .padding(.top, 14)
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
                .padding(.top, 4)
            HStack(spacing: 10) {
                VolumeBar(knob: 12, wide: true)
                OutputMenu(size: 14)
            }
            .padding(.top, 10)
            // Last in the column, so a long note about the sound moves nothing.
            QualityLine(track: track, lines: nil)
                .padding(.top, 12)
        }
    }

    private func song(_ palette: Palette, size: CGFloat, lines: Int = 2) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(track.title)
                    .font(.system(size: size, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(palette.text)
                    .lineLimit(lines)
                    .help(track.title)
                Spacer(minLength: 0)
                HeartButton(track: track, size: 19)
            }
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
            PlayPauseButton(diameter: 64)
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

/// What the player has to say ("Couldn't find …"), all of it: in the player bar, and under the
/// controls on Now Playing.
struct GlassNotice: View {
    @Environment(PlayerController.self) private var player
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let notice = player.notice {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "exclamationmark.circle.fill")
                Text(notice)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette(scheme, glass: true).warning)
            .accessibilityElement(children: .combine)
        }
    }
}

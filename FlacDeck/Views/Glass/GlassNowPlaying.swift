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
            let isMinimized = settings.showLyrics && settings.lyricsHaveRoom
            let isWide = width > 1180 && settings.showLyrics
            let threeColumns = isWide && !isMinimized
            NowPlayingPlaces(column: column, gap: width < 840 ? 32 : 44, upNextWidth: threeColumns ? min(width * 0.28, 440) : nil) {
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
                VStack(alignment: .leading, spacing: threeColumns ? 14 : 18) {
                    if settings.showLyrics {
                        lyrics
                    }
                    // Takes its room from the lyrics, so the controls stay where they are.
                    GlassNotice()
                }
                // In a wide window the card and the slim bar are in different places: one fades out
                // and the other in.
                let isBarInWideWindow = isWide && isMinimized
                GlassUpNext(maxHeight: threeColumns || !settings.showLyrics ? height - 28 : max(250, min(height * 0.56, 480)), isMinimized: isMinimized)
                    .id(isBarInWideWindow)
                    .transition(isBarInWideWindow ? LyricsRoom.barFade : LyricsRoom.openFade)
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

/// The places of the cover with its controls, the lyrics and Up Next: side by side, or Up Next under
/// the lyrics. They're the same views in both. While the window is being resized macOS asks a list
/// that goes away for its rows once more, and SwiftUI can stop the app then.
private struct NowPlayingPlaces: Layout {
    let column: CGFloat
    let gap: CGFloat
    /// None puts Up Next under the lyrics.
    let upNextWidth: CGFloat?
    private let spaceUnder: CGFloat = 24
    private let spaceBetween: CGFloat = 18

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let main = subviews[0], lyrics = subviews[1], upNext = subviews[2]
        let start = CGPoint(x: bounds.minX + column + gap, y: bounds.minY)
        let height = bounds.height - spaceUnder
        main.place(at: bounds.origin, proposal: ProposedViewSize(width: column, height: bounds.height))
        if let upNextWidth {
            let width = bounds.maxX - upNextWidth - gap - start.x
            lyrics.place(at: start, proposal: ProposedViewSize(width: width, height: height))
            upNext.place(at: CGPoint(x: bounds.maxX, y: bounds.minY), anchor: .topTrailing, proposal: ProposedViewSize(width: upNextWidth, height: bounds.height))
        } else {
            let width = bounds.maxX - start.x
            let upNextHeight = upNext.sizeThatFits(ProposedViewSize(width: width, height: height)).height
            let room = ProposedViewSize(width: width, height: max(height - upNextHeight - spaceBetween, 0))
            // With no lyrics (and no notice) it's empty, and Up Next is at the top.
            let lyricsHeight = lyrics.sizeThatFits(room).height
            lyrics.place(at: start, proposal: room)
            upNext.place(at: CGPoint(x: start.x, y: start.y + (lyricsHeight > 0 ? lyricsHeight + spaceBetween : 0)),
                         proposal: ProposedViewSize(width: width, height: height))
        }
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

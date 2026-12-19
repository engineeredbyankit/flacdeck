import SwiftUI

/// The floating bar at the bottom: the song, the controls over its progress, the format and
/// the volume. Clicking the song opens Now Playing.
struct PlayerBar: View {
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var scrubTime: Double?

    var body: some View {
        // In a narrow window the name and the volume get less room, so nothing is cut off.
        VStack(spacing: 0) {
            if settings.isGlass {
                // In full, in a row over the buttons: the bar grows upwards and they stay in place.
                GlassNotice()
                    .padding(.horizontal, 18)
                    .padding(.top, player.notice == nil ? 0 : 10)
            }
            ViewThatFits(in: .horizontal) {
                bar(nameWidth: 168, volumeWidth: 104)
                bar(nameWidth: 110, volumeWidth: 100)
                bar(nameWidth: 62, volumeWidth: 66)
            }
            .frame(height: 72)
        }
        .modifier(BarBackground(cornerRadius: 20))
    }

    private func bar(nameWidth: CGFloat, volumeWidth: CGFloat) -> some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        return HStack(spacing: 14) {
            HStack(spacing: 4) {
                currentSong(palette, width: nameWidth)
                HeartButton(track: player.currentTrack, size: 13)
            }
            VStack(spacing: 5) {
                controls(palette)
                progress(palette)
            }
            .frame(maxWidth: .infinity)
            // Always as wide, also with nothing in it, so the buttons stay where they are when a
            // message comes or goes or the next song has another format.
            ZStack(alignment: .trailing) {
                status
            }
            .frame(width: 104, alignment: .trailing)
            HStack(spacing: 6) {
                OutputMenu()
                VolumeBar(knob: 11)
                    .frame(width: volumeWidth)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 18)
    }

    private func currentSong(_ palette: Palette, width: CGFloat) -> some View {
        Button {
            ui.showNowPlaying.toggle()
        } label: {
            HStack(spacing: 12) {
                ArtworkView(track: player.currentTrack, size: 52, cornerRadius: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(player.currentTrack?.title ?? "Not playing")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Text(player.currentTrack?.displayArtist ?? "Pick a song to start")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                .frame(width: width, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(ui.showNowPlaying ? "Back to the library (⇧⌘P)" : "Show Now Playing (⇧⌘P)")
        .disabled(player.currentTrack == nil)
    }

    private func controls(_ palette: Palette) -> some View {
        HStack(spacing: 12) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(player.shuffle ? palette.on : palette.secondaryText)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .help(player.shuffle ? "Shuffle is on" : "Shuffle is off")
            .accessibilityLabel(player.shuffle ? "Shuffle on" : "Shuffle off")

            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(palette.text)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .help("Previous")
            .accessibilityLabel("Previous")

            PlayPauseButton(diameter: 38)

            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(palette.text)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .help("Next")
            .accessibilityLabel("Next")

            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? palette.secondaryText : palette.on)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .help("Repeat: \(player.repeatMode.title)")
            .accessibilityLabel("Repeat \(player.repeatMode.title)")
        }
        .buttonStyle(.plain)
    }

    private func progress(_ palette: Palette) -> some View {
        HStack(spacing: 8) {
            Text(Format.time(scrubTime ?? player.position))
                .frame(width: 38, alignment: .trailing)
            SongProgressBar(height: 3) { time in
                scrubTime = time
            }
            Text(Format.time(player.duration))
                .frame(width: 38, alignment: .leading)
        }
        .font(.system(size: 10))
        .monospacedDigit()
        .foregroundStyle(palette.secondaryText)
    }

    @ViewBuilder
    private var status: some View {
        // With Liquid Glass, notices have a row of their own in the bar (GlassNotice).
        if let notice = player.notice, !settings.isGlass {
            Text(notice)
                .font(.caption)
                .foregroundStyle(.orange)
                .multilineTextAlignment(.trailing)
                .lineLimit(4)
                .help(notice)
        } else if let track = player.currentTrack {
            PlayingFormatChip(track: track, small: true)
        }
    }
}

/// The bar's surface: Liquid Glass with that look (macOS 26 and later), otherwise a
/// frosted panel in the theme's colors with a thin outline and a soft shadow.
struct BarBackground: ViewModifier {
    var cornerRadius: CGFloat = 20
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if settings.isGlass {
            content.glassSurface(cornerRadius: cornerRadius)
        } else {
            panel(content)
        }
    }

    private func panel(_ content: Content) -> some View {
        let palette = Palette(scheme)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .background {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(palette.bar))
            }
            .overlay(shape.strokeBorder(palette.line, lineWidth: 1))
            .shadow(color: palette.barShadow, radius: 22, y: 14)
    }
}

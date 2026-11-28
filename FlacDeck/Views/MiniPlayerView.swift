import AppKit
import SwiftUI

/// A small window that floats above other windows: cover, song, controls and progress.
struct MiniPlayerView: View {
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var scheme
    @State private var scrubTime: Double?

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 14) {
            Button {
                ui.showNowPlaying = true
                MainWindow.show(using: openWindow)
            } label: {
                ArtworkView(track: player.currentTrack, size: 104, cornerRadius: 10)
            }
            .buttonStyle(.plain)
            .help("Open Now Playing")

            VStack(alignment: .leading, spacing: 0) {
                Text(player.currentTrack?.title ?? "Not playing")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                Text(player.currentTrack?.displayArtist ?? "FlacDeck")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 6) {
                    Button {
                        player.previous()
                    } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.text)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .help("Previous")
                    .accessibilityLabel("Previous")
            .accessibilityLabel("Previous")
                    PlayPauseButton(diameter: 36)
                    Button {
                        player.next()
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.text)
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .help("Next")
                    .accessibilityLabel("Next")
            .accessibilityLabel("Next")
                    Spacer(minLength: 4)
                    if let track = player.currentTrack {
                        PlayingFormatChip(track: track, small: true)
                    }
                }
                .buttonStyle(.plain)
                HStack(spacing: 8) {
                    Text(Format.time(scrubTime ?? player.position))
                    SongProgressBar(height: 3) { time in
                        scrubTime = time
                    }
                    Text(Format.time(player.duration))
                }
                .font(.system(size: 10))
                .monospacedDigit()
                .foregroundStyle(palette.secondaryText)
                .padding(.top, 6)
            }
        }
        // The window's own title bar (just the close button) sits above this.
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 14)
        .frame(width: 380, height: 120)
        .songTint()
        .windowBackground()
        .background {
            WindowConfigurator { window in
                // Stays on top and stays put: clicking the desktop (which moves windows aside
                // to show it) or another app doesn't hide it, and it's on every desktop.
                window.level = .floating
                window.hidesOnDeactivate = false
                var behavior = window.collectionBehavior
                // Each of these groups allows only one choice, so clear the others first.
                behavior.remove([.moveToActiveSpace, .managed, .transient, .fullScreenPrimary, .fullScreenNone])
                behavior.insert([.canJoinAllSpaces, .stationary, .fullScreenAuxiliary])
                if window.collectionBehavior != behavior {
                    window.collectionBehavior = behavior
                }
                window.isMovableByWindowBackground = true
                window.standardWindowButton(.miniaturizeButton)?.isHidden = true
                window.standardWindowButton(.zoomButton)?.isHidden = true
                if #unavailable(macOS 15) {
                    // macOS 15 and later keep it closed at launch on their own (FlacDeckApp).
                    window.isRestorable = false
                }
            }
        }
    }
}

import AppKit
import SwiftUI

/// The menus and their keyboard shortcuts. Space (play/pause) is handled in AppModel,
/// so it doesn't get in the way of typing in the search field.
struct PlaybackCommands: Commands {
    let player: PlayerController
    let ui: UIState
    let settings: AppSettings
    let sleepTimer: SleepTimer
    let updates: Updates
    @Environment(\.openWindow) private var openWindow

    /// The standard About panel with just "Version 1.0". Left to itself it adds the build
    /// number in brackets, "Version 1.0 (1.0)".
    static func showAbout() {
        NSApplication.shared.orderFrontStandardAboutPanel(options: [.version: ""])
    }

    var body: some Commands {
        // For AppKit code that needs to open the library window (see MainWindow).
        let _ = MainWindow.remember(openWindow)

        CommandGroup(replacing: .appInfo) {
            Button("About FlacDeck") {
                Self.showAbout()
            }
            Button("Check for Updates…") {
                updates.checkNow()
            }
            .disabled(!updates.canCheck)
        }

        CommandGroup(replacing: .newItem) {
            Button("New Playlist") {
                ui.newPlaylistRequest += 1
            }
            .keyboardShortcut("n")
        }

        CommandGroup(after: .textEditing) {
            Button("Search") {
                ui.searchFocusRequest += 1
            }
            .keyboardShortcut("f")
        }

        CommandMenu("Playback") {
            Button(player.isPlaying ? "Pause" : "Play") {
                player.togglePlayPause()
            }
            .disabled(!player.hasQueue)

            Button("Next") {
                player.next()
            }
            .keyboardShortcut(.rightArrow, modifiers: .command)

            Button("Previous") {
                player.previous()
            }
            .keyboardShortcut(.leftArrow, modifiers: .command)

            Divider()

            Button("Forward 10 Seconds") {
                player.skip(by: 10)
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])

            Button("Back 10 Seconds") {
                player.skip(by: -10)
            }
            .keyboardShortcut(.leftArrow, modifiers: [.command, .option])

            Divider()

            Button(player.shuffle ? "Turn Shuffle Off" : "Turn Shuffle On") {
                player.toggleShuffle()
            }
            .keyboardShortcut("s")

            Button("Repeat: \(player.repeatMode.title)") {
                player.cycleRepeat()
            }
            .keyboardShortcut("r")

            Divider()

            Button("Show Playing Song") {
                if ui.sidebar == .nowPlaying || ui.sidebar == .home || ui.sidebar == nil {
                    ui.sidebar = .folders
                }
                ui.requestReveal()
            }
            .keyboardShortcut("l")
            .disabled(player.currentTrack == nil)

            Button(ui.showNowPlaying ? "Hide Now Playing" : "Show Now Playing") {
                ui.showNowPlaying.toggle()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])

            Divider()

            Menu("Sleep Timer") {
                if sleepTimer.isActive {
                    Button("Turn Off Sleep Timer") {
                        sleepTimer.cancel()
                    }
                    Divider()
                }
                ForEach(SleepChoice.presets, id: \.self) { choice in
                    Button(choice.title) {
                        sleepTimer.start(choice)
                    }
                }
            }

            Button("Clear Up Next") {
                player.clearUpNext()
            }
            .disabled(player.upNext.isEmpty)
        }

        CommandGroup(before: .sidebar) {
            Button("Home") {
                ui.sidebar = .home
            }
            .keyboardShortcut("0")

            Button("Folders") {
                ui.sidebar = .folders
            }
            .keyboardShortcut("1")

            Button("All Songs") {
                ui.sidebar = .allSongs
            }
            .keyboardShortcut("2")

            Button("Albums") {
                ui.sidebar = .albums
            }
            .keyboardShortcut("3")

            Button("Artists") {
                ui.sidebar = .artists
            }
            .keyboardShortcut("4")

            Divider()

            Button("Switch Between Light and Dark") {
                settings.toggleLightDark()
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])

            Divider()
        }

        CommandGroup(before: .windowList) {
            Button("Mini Player") {
                openWindow(id: "mini")
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
            Divider()
        }
    }
}

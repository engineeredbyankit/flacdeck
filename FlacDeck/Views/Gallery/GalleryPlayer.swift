import SwiftUI

/// The player on the left of the Gallery look: cover, song, controls, what the output does,
/// and Up Next. With Now Playing open the cover is on that page, and Up Next gets its room.
struct GalleryPlayer: View {
    @Environment(PlayerController.self) private var player
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui
    @Environment(SleepTimer.self) private var sleepTimer
    @Environment(\.colorScheme) private var scheme

    /// The song, progress, controls and volume with a note of two lines, and the least Up Next
    /// gets. Worked out with fixed numbers, so the controls stay where they are when a note
    /// gets longer: only Up Next gets shorter.
    private static let controlsHeight: CGFloat = 236
    private static let upNextMinimum: CGFloat = 150

    var body: some View {
        let palette = Palette(scheme)
        GeometryReader { geometry in
            let width = geometry.size.width
            let coverHeight = min(max(geometry.size.height - Self.controlsHeight - Self.upNextMinimum, 140), width)
            VStack(alignment: .leading, spacing: 0) {
                if ui.showNowPlaying, player.currentTrack != nil {
                    // The traffic lights' place.
                    Color.clear
                        .frame(height: 46)
                        .overlay(WindowDragArea())
                } else {
                    cover(width: width, height: coverHeight)
                }
                GalleryPlayerControls(showsQuality: !ui.showNowPlaying)
                    .padding(.horizontal, GalleryLayout.panelSide)
                    .padding(.top, 14)
                    .padding(.bottom, 12)
                Rectangle()
                    .fill(palette.line)
                    .frame(height: 1)
                GalleryUpNext()
                    .padding(.top, 12)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .clipped()
                footer(palette)
            }
            .frame(width: width, height: geometry.size.height, alignment: .top)
        }
        .background(palette.panel.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Player")
    }

    private func cover(width: CGFloat, height: CGFloat) -> some View {
        Button {
            ui.showNowPlaying = true
        } label: {
            GalleryCover(track: player.currentTrack, width: width, height: height)
                // Calms the picture behind the traffic lights.
                .overlay(alignment: .top) {
                    LinearGradient(colors: [.black.opacity(0.38), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 52)
                        .opacity(player.currentTrack == nil ? 0 : 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(player.currentTrack == nil)
        .help("Show Now Playing (⇧⌘P)")
        .accessibilityLabel("Show Now Playing")
        .contextMenu {
            if let track = player.currentTrack {
                SongMenu(tracks: [track])
            }
        }
        .overlay(alignment: .top) {
            WindowDragArea()
                .frame(height: 30)
        }
    }

    /// What the library is doing and the sleep timer, only while there's something to say.
    @ViewBuilder
    private func footer(_ palette: Palette) -> some View {
        if !library.statusText.isEmpty || sleepTimer.summary != nil {
            VStack(alignment: .leading, spacing: 6) {
                if !library.statusText.isEmpty {
                    HStack(spacing: 7) {
                        if library.isScanning {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text(library.statusText)
                            .lineLimit(2)
                            .help(library.statusText)
                    }
                }
                if let summary = sleepTimer.summary {
                    Label(summary, systemImage: "moon.zzz")
                        .help("Sleep timer. Turn it off with the moon button at the top or in the Playback menu.")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(palette.secondaryText)
            .padding(.horizontal, GalleryLayout.panelSide)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(palette.line)
                    .frame(height: 1)
            }
        }
    }
}

/// The song, its progress, the controls, the volume and what the output does.
private struct GalleryPlayerControls: View {
    let showsQuality: Bool
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme
    @State private var scrubTime: Double?

    var body: some View {
        let palette = Palette(scheme)
        let track = player.currentTrack
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        ui.showNowPlaying.toggle()
                    } label: {
                        Text(track?.title ?? "Not playing")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                            .contentShape(Rectangle())
                    }
                    .help(track.map { $0.title + (ui.showNowPlaying ? "\nBack to the library (⇧⌘P)" : "\nShow Now Playing (⇧⌘P)") } ?? "")
                    Button {
                        if let name = track.flatMap({ Catalog.artistNames(of: $0).first }) {
                            ui.open(artist: Catalog.artistID(name))
                        }
                    } label: {
                        Text(track?.displayArtist ?? "Pick a song to start")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                            .contentShape(Rectangle())
                    }
                    .help(track.map { "\($0.displayArtist)\nGo to the artist" } ?? "")
                }
                .buttonStyle(GalleryTextButtonStyle())
                .disabled(track == nil)
                Spacer(minLength: 0)
                HeartButton(track: track, size: 15)
            }
            SongProgressBar(height: 4) { time in
                scrubTime = time
            }
            .padding(.top, 8)
            times(track, palette)
            controls(palette)
                .padding(.top, 5)
            HStack(spacing: 8) {
                VolumeBar(knob: 11, wide: true)
                OutputMenu(size: 13)
            }
            .padding(.top, 6)
            notes(track, palette)
        }
    }

    private func times(_ track: Track?, _ palette: Palette) -> some View {
        let time = scrubTime ?? player.position
        return HStack {
            Text(Format.time(time))
            Spacer()
            Text((player.duration > 0 ? "-" : "") + Format.time(max(player.duration - time, 0)))
                .help("Length: \(Format.time(player.duration))")
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .foregroundStyle(palette.secondaryText)
        .frame(height: 20)
        .overlay {
            if showsQuality, let track {
                PlayingFormatChip(track: track, small: true)
            }
        }
    }

    private func controls(_ palette: Palette) -> some View {
        HStack(spacing: 0) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(player.shuffle ? palette.on : palette.secondaryText)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .help(player.shuffle ? "Shuffle is on" : "Shuffle is off")
            .accessibilityLabel(player.shuffle ? "Shuffle on" : "Shuffle off")
            Spacer(minLength: 0)
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(palette.text)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .help("Previous")
            .accessibilityLabel("Previous")
            Spacer(minLength: 0)
            PlayPauseButton(diameter: 48)
            Spacer(minLength: 0)
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 19))
                    .foregroundStyle(palette.text)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .help("Next")
            .accessibilityLabel("Next")
            Spacer(minLength: 0)
            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(player.repeatMode == .off ? palette.secondaryText : palette.on)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .help("Repeat: \(player.repeatMode.title)")
            .accessibilityLabel("Repeat \(player.repeatMode.title)")
        }
        .buttonStyle(.plain)
    }

    /// Under the controls, so a long note pushes only Up Next down.
    @ViewBuilder
    private func notes(_ track: Track?, _ palette: Palette) -> some View {
        if let notice = player.notice {
            GalleryNotice(text: notice)
                .padding(.top, 9)
        }
        if showsQuality, let track {
            QualityLine(track: track, lines: nil, showsChip: false)
                .padding(.top, 9)
        }
    }
}

/// "Paused because the output changed" and the like, in full.
struct GalleryNotice: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11))
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Palette(scheme).warning)
        .accessibilityElement(children: .combine)
    }
}

/// A title or an artist that opens something: underlined while the pointer is on it.
struct GalleryTextButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .underline(hovering && isEnabled)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .onHover { hovering = $0 }
    }
}

/// The songs after this one, down to the bottom of the panel.
private struct GalleryUpNext: View {
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(PlaylistModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        let upcoming = player.upNextStart
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Up Next")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(palette.text)
                    Spacer(minLength: 0)
                    if !upcoming.isEmpty {
                        Button("Save as Playlist") {
                            ui.saveUpNextRequest += 1
                        }
                        .disabled(!upcoming.contains(where: \.track.isInLibrary))
                        .help("Save these songs as a playlist, in this order")
                        Button("Clear") {
                            player.clearUpNext()
                        }
                        .help("Take every song after this one out of the queue")
                    }
                }
                .buttonStyle(GalleryTextButtonStyle())
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.secondaryText)
                if let line = line(player.upNextCount) {
                    Text(line)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                        .help(line)
                }
            }
            .padding(.horizontal, GalleryLayout.panelSide)
            .padding(.bottom, upcoming.isEmpty ? 6 : 0)
            if upcoming.isEmpty {
                Text(emptyLine)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, GalleryLayout.panelSide)
                    .padding(.top, 2)
            } else {
                UpNextSongs(entries: upcoming, rowHeight: 46) { entry, isSelected in
                    GalleryUpNextRow(entry: entry, isSelected: isSelected) {
                        player.removeFromUpNext([entry.id])
                    }
                    .listRowSeparator(.hidden)
                }
                .frame(maxHeight: .infinity)
            }
        }
    }

    private var emptyLine: String {
        if player.currentTrack == nil {
            return "Nothing here yet. Play a list of songs, or use Play Next or Add to Queue on any song."
        }
        return player.repeatMode == .one ? "This song repeats." : "Nothing after this song. Use Play Next or Add to Queue on any song."
    }

    /// "70 songs, playing from Late Night Phere"
    private func line(_ count: Int) -> String? {
        let songs = count == 0 ? nil : (count == 1 ? "1 song" : "\(count.formatted()) songs")
        let source = PlaySource.name(player.context, playlists: playlists, library: library)
        switch (songs, source) {
        case (let songs?, let source?): return "\(songs), playing from \(source)"
        case (let songs?, nil): return songs
        case (nil, let source?): return "Playing from \(source)"
        case (nil, nil): return nil
        }
    }
}

private struct GalleryUpNextRow: View {
    let entry: QueueEntry
    let isSelected: Bool
    let onRemove: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let palette = Palette(scheme)
        HStack(spacing: 10) {
            ArtworkView(track: entry.track, size: 36, cornerRadius: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.track.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                Text(entry.track.displayArtist)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if hovering {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 24, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove from Up Next")
                .accessibilityLabel("Remove from Up Next")
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.time(entry.track.duration))
                        .font(.system(size: 12))
                        .monospacedDigit()
                    Text(entry.track.formatSummary)
                        .font(.system(size: 10, weight: entry.track.isHiRes ? .bold : .regular))
                        .foregroundStyle(entry.track.isHiRes ? palette.text : palette.secondaryText)
                }
                .foregroundStyle(palette.secondaryText)
                .fixedSize()
            }
        }
        .frame(height: 44)
        .rowBox(isSelected ? palette.selectedRow : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help("\(entry.track.title)\n\(entry.track.displayArtist)")
    }
}

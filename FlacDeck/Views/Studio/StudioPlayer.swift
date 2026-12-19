import SwiftUI

/// The panel on the right, always there: the playing song with its controls, what the output
/// does with it, and Up Next in the rest of the height.
struct StudioPlayer: View {
    let width: CGFloat
    let height: CGFloat
    @Environment(PlayerController.self) private var player
    @Environment(\.colorScheme) private var scheme

    /// Everything but the cover, with two lines for the sound note and two songs of Up Next.
    private let restHeight: CGFloat = 378

    var body: some View {
        let track = player.currentTrack
        // In a low window the cover gets smaller first. It's always whole: from edge to edge,
        // or a smaller one with space around it.
        let room = height - restHeight
        let fills = room >= width
        let side = fills ? width : max(min(room - 14, width - 32), 96)
        VStack(spacing: 0) {
            StudioCover(track: track, side: side, cornerRadius: fills ? 0 : 10)
                .padding(.top, fills ? 0 : 14)
            VStack(alignment: .leading, spacing: 0) {
                StudioSongTitle(track: track)
                    .padding(.top, 14)
                StudioProgress(track: track)
                    .padding(.top, 10)
                controls
                    .padding(.top, 4)
                HStack(spacing: 10) {
                    VolumeBar(knob: 11, wide: true)
                    OutputMenu(size: 13)
                }
                .padding(.top, 6)
                // Under the controls, so a long note pushes Up Next down and not the buttons.
                StudioSoundNote(track: track)
                    .padding(.top, 6)
            }
            // Up Next gives way to a long note.
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            Rectangle()
                .fill(Palette(scheme).line)
                .frame(height: 1)
                .padding(.top, 10)
            StudioUpNext()
                .frame(maxHeight: .infinity, alignment: .top)
                .clipped()
        }
        .frame(width: width, height: height, alignment: .top)
    }

    private var controls: some View {
        let palette = Palette(scheme)
        return HStack(spacing: 0) {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(player.shuffle ? palette.on : palette.secondaryText)
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
            }
            .help(player.shuffle ? "Shuffle is on" : "Shuffle is off")
            .accessibilityLabel(player.shuffle ? "Shuffle on" : "Shuffle off")
            Spacer(minLength: 0)
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.system(size: 18))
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
                    .font(.system(size: 18))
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
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
            }
            .help("Repeat: \(player.repeatMode.title)")
            .accessibilityLabel("Repeat \(player.repeatMode.title)")
        }
        .buttonStyle(.plain)
        // The first and last symbols line up with the text's edges.
        .padding(.horizontal, -7)
        .frame(height: 50)
    }
}

/// The playing song's cover at full quality. Clicking it opens Now Playing, or goes back.
private struct StudioCover: View {
    let track: Track?
    let side: CGFloat
    let cornerRadius: CGFloat
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme
    @State private var image: CGImage?
    @State private var shownPath: String?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Button {
            ui.showNowPlaying.toggle()
        } label: {
            ZStack {
                Rectangle().fill(StudioColors(scheme).tile)
                if let image, track != nil {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "music.note")
                        .font(.system(size: side * 0.26, weight: .ultraLight))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: side, height: side)
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(track == nil)
        .help(track == nil ? "" : ui.showNowPlaying ? "Back to the library (⇧⌘P)" : "Show Now Playing (⇧⌘P)")
        .accessibilityLabel(ui.showNowPlaying ? "Back to the library" : "Show Now Playing")
        .contextMenu {
            if let track {
                SongMenu(tracks: [track])
            }
        }
        .task(id: track?.path) {
            guard let track else {
                image = nil
                shownPath = nil
                return
            }
            if shownPath != track.path {
                image = ArtworkStore.shared.cachedCGImage(for: track, pixelSize: 128)
            }
            let large = await ArtworkStore.shared.largeImage(for: track, maxPixel: 1000)
            guard !Task.isCancelled else { return }
            image = large ?? image
            shownPath = track.path
        }
    }
}

/// Title, artist and the heart.
private struct StudioSongTitle: View {
    let track: Track?
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Button {
                    ui.showNowPlaying.toggle()
                } label: {
                    Text(track?.title ?? "Not playing")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                }
                .disabled(track == nil)
                .help(track?.title ?? "")
                Button {
                    if let track, let name = Catalog.artistNames(of: track).first {
                        ui.open(artist: Catalog.artistID(name))
                    }
                } label: {
                    Text(track?.displayArtist ?? "Pick a song to start")
                        .font(.system(size: 13))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                .disabled(track == nil)
                .help(track.map { "Go to the artist, \($0.displayArtist)" } ?? "")
            }
            .buttonStyle(PlainTextButtonStyle())
            Spacer(minLength: 0)
            HeartButton(track: track, size: 16)
                .padding(.trailing, -7)
        }
        .frame(height: 36)
    }
}

/// A text that's a button, without dimming when there's nothing to click.
struct PlainTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

/// The progress with the times under it, and the song's format between them. On its own, so only
/// this is drawn again as the song plays.
private struct StudioProgress: View {
    let track: Track?
    @Environment(PlayerController.self) private var player
    @Environment(\.colorScheme) private var scheme
    @State private var scrubTime: Double?

    var body: some View {
        let position = scrubTime ?? player.position
        VStack(spacing: 2) {
            SongProgressBar(height: 4) { time in
                scrubTime = time
            }
            HStack {
                Text(Format.time(position))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let track {
                    PlayingFormatChip(track: track, small: true)
                }
                Text((track == nil ? "" : "-") + Format.time(max(player.duration - position, 0)))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(Palette(scheme).secondaryText)
            .frame(height: 18)
        }
    }
}

/// What the output does with the song ("Bit-perfect at 24-bit 96 kHz, exclusive"), and the
/// player's notices ("Paused because the output changed"). As many lines as they need.
private struct StudioSoundNote: View {
    let track: Track?
    @Environment(PlayerController.self) private var player
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = StudioColors(scheme)
        VStack(alignment: .leading, spacing: 5) {
            if let track {
                let warns = player.rateNote != nil && player.switchingToRate == nil
                let note = note(track)
                if !note.isEmpty {
                    line(note, symbol: warns ? "exclamationmark.triangle.fill" : "waveform.path",
                         color: warns ? colors.warning : Palette(scheme).secondaryText)
                        .help(player.outputName.isEmpty ? "" : "Output: \(player.outputName)")
                }
            } else if !through.isEmpty {
                line(through, symbol: "waveform.path", color: Palette(scheme).secondaryText)
            }
            if let notice = player.notice {
                line(notice, symbol: "info.circle.fill", color: colors.warning)
            }
        }
        // Room for two lines, so Up Next stays where it is from song to song.
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
    }

    /// Before the first song plays the output says nothing yet: then just where it will play.
    private func note(_ track: Track) -> String {
        let note = QualityLine.note(for: track, player: player)
        return note.isEmpty || note == player.outputName ? through : note
    }

    private var through: String {
        let output = player.outputName.isEmpty ? player.macOutputName : player.outputName
        return output.isEmpty ? "" : "Plays through \(output)"
    }

    private func line(_ text: String, symbol: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 13)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
    }
}

/// The songs after this one: drag to reorder, Delete or the x to take one out, double-click to
/// jump to it.
private struct StudioUpNext: View {
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(PlaylistModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        let upcoming = player.upNextStart
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Up Next")
                    .font(.system(size: 13, weight: .bold))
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
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(palette.secondaryText)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            if let detail = detail(player.upNextCount) {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
                    .help(detail)
                    .padding(.horizontal, 16)
                    .padding(.top, 1)
            }
            if upcoming.isEmpty {
                Text(player.currentTrack == nil ? "The songs that play next show up here." : player.repeatMode == .one ? "This song repeats." : "Nothing after this song. Use Play Next or Add to Queue on any song.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            } else {
                UpNextSongs(entries: upcoming, rowHeight: 48) { entry, isSelected in
                    StudioUpNextRow(entry: entry, isSelected: isSelected) {
                        player.removeFromUpNext([entry.id])
                    }
                    .listRowSeparator(.hidden)
                }
            }
        }
    }

    /// "70 songs, playing from Cassette Chronicles"
    private func detail(_ count: Int) -> String? {
        let songs = count == 0 ? nil : count == 1 ? "1 song" : "\(count.formatted()) songs"
        guard player.currentTrack != nil, let source = PlaySource.name(player.context, playlists: playlists, library: library) else { return songs }
        return songs.map { "\($0), playing from \(source)" } ?? "Playing from \(source)"
    }
}

/// Title over artist, with the length and the format at their ends.
private struct StudioUpNextRow: View {
    let entry: QueueEntry
    let isSelected: Bool
    let onRemove: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let palette = Palette(scheme)
        let track = entry.track
        HStack(spacing: 10) {
            ArtworkView(track: track, size: 36, cornerRadius: 6)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(track.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if hovering {
                        Button(action: onRemove) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(palette.secondaryText)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Remove from Up Next")
                        .accessibilityLabel("Remove from Up Next")
                    } else {
                        Text(Format.time(track.duration))
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize()
                    }
                }
                .frame(height: 16)
                HStack(spacing: 8) {
                    Text(track.displayArtist)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(track.formatSummary)
                        .font(.system(size: 10, weight: track.isHiRes ? .bold : .regular))
                        .foregroundStyle(track.isHiRes ? palette.text : palette.secondaryText)
                        .fixedSize()
                }
                .frame(height: 15)
            }
        }
        .frame(height: 46)
        .rowBox(isSelected ? palette.selectedRow : .clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

import SwiftUI

/// The playing song: big cover, controls and quality on the left; lyrics and Up Next on the right.
struct NowPlayingView: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Group {
            if let track = player.currentTrack {
                GeometryReader { geometry in
                    let wide = geometry.size.width > 760
                    let byHeight = geometry.size.height - 330
                    let byWidth = wide ? geometry.size.width * 0.36 : geometry.size.width - 96
                    let side = max(200, min(byHeight, byWidth, 440))
                    HStack(alignment: .top, spacing: 52) {
                        NowPlayingMain(track: track, coverSide: side)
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
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "music.note",
                                       description: Text("Pick a song in Home, Folders, Albums or All Songs."))
            }
        }
        .mainToolbar()
        .navigationTitle("Now Playing")
    }
}

struct NowPlayingMain: View {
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

/// "FLAC 24/96  Plays at 96 kHz, no resampling", or what the output does instead, or
/// "Switching to 96 kHz…" while the output changes rate for the next song.
struct QualityLine: View {
    let track: Track
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 9) {
            PlayingFormatChip(track: track)
            Text(note)
                .font(.system(size: 12))
                .foregroundStyle(player.rateNote == nil || player.switchingToRate != nil
                    ? Palette(scheme, glass: settings.isGlass).secondaryText : Color.orange)
                .lineLimit(2)
        }
        .help(player.outputName.isEmpty ? "" : "Output: \(player.outputName)")
    }

    private var note: String {
        // The short pause before a song at another sample rate: the output is changing rate.
        if let rate = player.switchingToRate {
            return "Switching to \(Format.sampleRate(rate))…"
        }
        if let rateNote = player.rateNote {
            return rateNote
        }
        guard player.outputSampleRate > 0, track.sampleRate > 0 else {
            return player.outputName.isEmpty ? "" : player.outputName
        }
        let rate = Format.sampleRate(player.outputSampleRate)
        let output = Self.heardBits(song: track.bitDepth, output: player.outputBits).map { "\($0)-bit \(rate)" } ?? rate
        // With ReplayGain on, the note says what it does, and never "bit-perfect".
        if player.replayGainMode != .off {
            guard let gain = player.replayGain else {
                return "Plays at \(output), no ReplayGain tags" + (player.isEqualized ? ", equalizer on" : "")
            }
            let decibels = gain.decibels.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
            return "Plays at \(output), ReplayGain \(decibels) dB" + (player.isEqualized ? ", equalizer on" : "")
        }
        if player.isEqualized {
            return "Plays at \(output), equalizer on"
        }
        if Int(player.outputSampleRate.rounded()) == track.sampleRate {
            if isBitPerfectButForVolume {
                return player.volumeLeavesMusicUntouched
                    ? "Bit-perfect at \(output), exclusive"
                    : "Plays at \(output), bit-perfect at 100% volume"
            }
            return "Plays at \(output), no resampling"
        }
        return "Plays at \(output)"
    }

    /// The bits the song plays with: all of its own when the output takes at least as many (a
    /// 24-bit song in a 32-bit output is still 24 bits, with zeros below), else the output's.
    /// Nil for songs without a fixed bit depth (MP3, AAC) or an output that didn't say.
    static func heardBits(song: Int, output: Int) -> Int? {
        guard song > 0, output > 0 else { return nil }
        return min(song, output)
    }

    /// Every bit of the file reaches the output untouched, but for FlacDeck's own volume: the
    /// song's own rate (checked by the caller), enough bits, and the output to itself with no
    /// other app on it. The volume is the last condition: left to the Mac, or at 100%.
    private var isBitPerfectButForVolume: Bool {
        player.isExclusive && player.sharedWith == nil
            && track.bitDepth > 0 && track.bitDepth <= 24 && player.outputBits >= track.bitDepth
    }
}

/// The cover at full quality, made from the song's original picture, with the cover's
/// color glowing softly behind it.
struct LargeArtwork: View {
    let track: Track
    let side: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(ThemeModel.self) private var theme
    @State private var image: CGImage?
    @State private var shownPath: String?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack {
            shape.fill(.quaternary)
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: side * 0.3, weight: .ultraLight))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(shape)
        .overlay {
            if scheme == .dark {
                shape.strokeBorder(.white.opacity(0.06), lineWidth: 1)
            }
        }
        .coverGlow(theme.coverColor(for: scheme), scheme: scheme)
        .task(id: track.path) {
            if shownPath != track.path {
                image = ArtworkStore.shared.cachedCGImage(for: track, pixelSize: 128)
            }
            let large = await ArtworkStore.shared.largeImage(for: track, maxPixel: 1400)
            guard !Task.isCancelled else { return }
            image = large ?? image
            shownPath = track.path
        }
    }
}

/// The songs after this one. Drag to reorder, Delete or the x to take one out, double-click
/// (or Play Now) to jump to it.
struct UpNextList: View {
    var fillsHeight = false
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(PlaylistModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var selection = Set<UUID>()

    private let rowHeight: CGFloat = 52

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        let upcoming = player.upNext
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Up Next")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(palette.text)
                if let source {
                    Text("Playing from \(source)")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if !upcoming.isEmpty {
                    Text(upcoming.count == 1 ? "1 song" : "\(upcoming.count) songs")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                    Button("Save…") {
                        ui.saveUpNextRequest += 1
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .disabled(!upcoming.contains(where: \.track.isInLibrary))
                    .help("Save these songs as a playlist, in this order")
                    Button("Clear") {
                        selection = []
                        player.clearUpNext()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.secondaryText)
                    .help("Take every song after this one out of the queue")
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 6)
            if upcoming.isEmpty {
                Text(player.repeatMode == .one ? "This song repeats." : "Nothing after this song. Use Play Next or Add to Queue on any song.")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
            } else {
                List(selection: $selection) {
                    ForEach(upcoming) { entry in
                        UpNextRow(entry: entry) {
                            remove([entry.id])
                        }
                        .tag(entry.id)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                    }
                    .onMove { offsets, destination in
                        player.moveUpNext(fromOffsets: offsets, toOffset: destination)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, rowHeight)
                .onDeleteCommand {
                    remove(selection)
                }
                .contextMenu(forSelectionType: UUID.self) { ids in
                    let chosen = upcoming.filter { ids.contains($0.id) }
                    if chosen.count == 1, let entry = chosen.first {
                        Button("Play Now") {
                            player.play(entryID: entry.id)
                        }
                    }
                    Button("Remove from Up Next") {
                        remove(ids)
                    }
                    if !chosen.isEmpty {
                        Divider()
                        SongMenu(tracks: chosen.map(\.track))
                    }
                } primaryAction: { ids in
                    if let id = ids.first {
                        player.play(entryID: id)
                    }
                }
                .frame(height: fillsHeight ? nil : min(CGFloat(upcoming.count), 4.5) * rowHeight + 4)
                .frame(maxHeight: fillsHeight ? .infinity : nil)
            }
        }
    }

    private func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        selection.subtract(ids)
        player.removeFromUpNext(ids)
    }

    private var source: String? {
        switch player.context {
        case .folder(let path):
            return (path as NSString).lastPathComponent
        case .playlist(let id):
            return playlists.playlist(id: id)?.name
        case .album(let id):
            return library.album(id: id)?.title
        case .artist(let id):
            return library.artist(id: id)?.name
        case .allSongs:
            return "All Songs"
        case .favorites:
            return "Favorites"
        case .search:
            return "Search"
        case .home:
            return "Home"
        case nil:
            return nil
        }
    }
}

struct UpNextRow: View {
    let entry: QueueEntry
    let onRemove: () -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 12) {
            ArtworkView(track: entry.track, size: 40, cornerRadius: 6)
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
            Spacer(minLength: 8)
            FormatChip(text: entry.track.formatSummary, small: true)
            ZStack(alignment: .trailing) {
                Text(Format.time(entry.track.duration))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(palette.secondaryText)
                    .opacity(hovering ? 0 : 1)
                if hovering {
                    Button {
                        onRemove()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .help("Remove from Up Next")
                }
            }
            .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 4)
        .frame(height: 50)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

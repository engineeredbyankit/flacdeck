import SwiftUI

/// The playing song. Each look has its own page.
struct NowPlayingView: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Group {
            if let track = player.currentTrack {
                switch settings.look {
                case .glass: GlassNowPlaying(track: track)
                case .gallery: GalleryNowPlaying(track: track)
                case .studio: StudioNowPlaying(track: track)
                }
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "music.note",
                                       description: Text("Pick a song in Home, Folders, Albums or All Songs."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .mainToolbar()
        .hidesToolbarTitle()
        .navigationTitle("Now Playing")
    }
}

/// "FLAC 24/96  Plays at 96 kHz, no resampling", or what the output does instead, or
/// "Switching to 96 kHz…" while the output changes rate for the next song.
struct QualityLine: View {
    let track: Track
    /// How many lines a long note may take; nil for as many as it needs.
    var lines: Int? = 2
    /// Off where the format chip is already next to it.
    var showsChip = true
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 9) {
            if showsChip {
                PlayingFormatChip(track: track)
            }
            Text(Self.note(for: track, player: player))
                .font(.system(size: 12))
                .foregroundStyle(player.rateNote == nil || player.switchingToRate != nil
                    ? palette.secondaryText : palette.warning)
                .lineLimit(lines)
                .fixedSize(horizontal: false, vertical: lines == nil)
        }
        .help(player.outputName.isEmpty ? "" : "Output: \(player.outputName)")
    }

    /// What the output does with the song. Studio shows it on its own, with the chip elsewhere.
    static func note(for track: Track, player: PlayerController) -> String {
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
        let output = heardBits(song: track.bitDepth, output: player.outputBits).map { "\($0)-bit \(rate)" } ?? rate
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
            if isBitPerfectButForVolume(track, player) {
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
    private static func isBitPerfectButForVolume(_ track: Track, _ player: PlayerController) -> Bool {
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

/// Where the music plays from: "Late Night Phere", "All Songs".
enum PlaySource {
    static func name(_ context: PlayContext?, playlists: PlaylistModel, library: LibraryModel) -> String? {
        switch context {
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

/// The songs of Up Next, each drawn by `row`, which is told whether it's selected and draws its own
/// highlight (UpNextHighlight). Drag to reorder, Delete to take the selected ones out, double-click
/// (or Play Now) to jump to one.
struct UpNextSongs<Row: View>: View {
    let entries: [QueueEntry]
    let rowHeight: CGFloat
    @ViewBuilder var row: (QueueEntry, Bool) -> Row
    @Environment(PlayerController.self) private var player
    @State private var selection = Set<UUID>()

    var body: some View {
        List(selection: $selection) {
            ForEach(entries) { entry in
                row(entry, selection.contains(entry.id))
                    .background(SystemSelectionOff())
                    .tag(entry.id)
                    .listRowInsets(EdgeInsets())
            }
            .onMove { offsets, destination in
                player.moveUpNext(fromOffsets: offsets, toOffset: destination)
            }
            UpNextMore()
        }
        // Not .plain: that one has square edges around a right-clicked song. This one adds 16 points
        // on each side, and 10 above the first song and below the last.
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .safeAreaPadding(.bottom, 6)
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 10)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 22)
            }
        }
        .environment(\.defaultMinListRowHeight, rowHeight)
        .onDeleteCommand {
            remove(selection)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            let chosen = entries.filter { ids.contains($0.id) }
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
    }

    private func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        selection.subtract(ids)
        player.removeFromUpNext(ids)
    }
}

/// The end of a long Up Next: how many songs come after the ones shown.
struct UpNextMore: View {
    @Environment(PlayerController.self) private var player

    var body: some View {
        let more = player.upNextCount - PlayerController.upNextShown
        if more > 0 {
            Text(more == 1 ? "and 1 more song" : "and \(more.formatted()) more songs")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .listRowSeparator(.hidden)
                .selectionDisabled()
        }
    }
}

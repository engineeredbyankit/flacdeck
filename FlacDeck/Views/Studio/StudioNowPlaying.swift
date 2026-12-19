import SwiftUI

/// Now Playing in the Studio look: the lyrics, big, and what there is to know about the song in
/// tiles under them, which fold into a slim bar. The cover, the controls and Up Next are in the
/// panel on the right.
struct StudioNowPlaying: View {
    let track: Track
    @Environment(AppSettings.self) private var settings

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            VStack(alignment: .leading, spacing: 0) {
                if settings.showLyrics {
                    StudioNowPlayingTitle(track: track, size: PageStyle.studio.titleSize)
                    LyricsPanel(track: track)
                        .environment(\.lyricSize, min(max(width * 0.038, 24), 38).rounded())
                        .frame(maxHeight: .infinity)
                        .padding(.top, 14)
                } else {
                    // Without lyrics the song's name is the page.
                    Spacer(minLength: 0)
                    StudioNowPlayingTitle(track: track, size: min(max(width * 0.075, 40), 76).rounded())
                        .padding(.bottom, 28)
                }
                // Without lyrics there's nothing to make room for.
                let canFold = settings.showLyrics
                // It moves as one, with the edge of the lyrics, so they never lie on the tiles.
                ZStack(alignment: .top) {
                    if canFold, settings.lyricsHaveRoom {
                        StudioSongFacts(track: track, style: .bar)
                            .transition(LyricsRoom.barFade)
                    } else {
                        StudioSongFacts(track: track, style: .tiles(columns: width > 960 ? 4 : 2, canFold: canFold))
                            .transition(LyricsRoom.openFade)
                    }
                }
                .geometryGroup()
                .padding(.top, 8)
            }
            .pageEdges()
            .padding(.top, PageStyle.studio.top)
            .padding(.bottom, 24)
        }
    }
}

/// The song's name, artist and album. The last two open their pages.
private struct StudioNowPlayingTitle: View {
    let track: Track
    let size: CGFloat
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        let isBig = size > 36
        let album = library.album(of: track)
        VStack(alignment: .leading, spacing: isBig ? 8 : 3) {
            Text(track.title)
                .font(.system(size: size, weight: .bold))
                .tracking(isBig ? -size * 0.025 : -0.4)
                .foregroundStyle(palette.text)
                .lineLimit(isBig ? 3 : 2)
                .minimumScaleFactor(0.7)
                .help(track.title)
            HStack(spacing: 6) {
                Button {
                    if let name = Catalog.artistNames(of: track).first {
                        ui.open(artist: Catalog.artistID(name))
                    }
                } label: {
                    Text(track.displayArtist)
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                }
                .help("Go to the artist")
                .layoutPriority(1)
                Text("·")
                    .foregroundStyle(palette.secondaryText)
                    .accessibilityHidden(true)
                Button {
                    if let album {
                        ui.open(album: album.id)
                    }
                } label: {
                    Text(albumLine)
                        .foregroundStyle(palette.secondaryText)
                }
                .disabled(album == nil)
                .help("Go to the album")
            }
            .font(.system(size: isBig ? 17 : 14))
            .lineLimit(1)
            .buttonStyle(PlainTextButtonStyle())
        }
    }

    private var albumLine: String {
        if let year = track.year, year > 0 {
            return "\(track.displayAlbum), \(year)"
        }
        return track.displayAlbum
    }
}

/// The format, what the output does, the album and where the music plays from.
private struct StudioSongFacts: View {
    enum Style {
        case tiles(columns: Int, canFold: Bool)
        /// All four in one line.
        case bar
    }

    let track: Track
    let style: Style
    @Environment(PlayerController.self) private var player
    @Environment(LibraryModel.self) private var library
    @Environment(PlaylistModel.self) private var playlists
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch style {
        case .tiles(let columns, let canFold):
            tiles(columns: columns, canFold: canFold)
        case .bar:
            bar
        }
    }

    private func tiles(columns: Int, canFold: Bool) -> some View {
        let album = library.album(of: track)
        return Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            if columns == 4 {
                GridRow {
                    format
                    output()
                    albumTile(album)
                    source(hasButton: canFold)
                }
            } else {
                GridRow {
                    format
                    output(hasButton: canFold)
                }
                GridRow {
                    albumTile(album)
                    source()
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .topTrailing) {
            if canFold {
                Button {
                    LyricsRoom.give(true)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(StudioDiscStyle())
                .padding(7)
                .help("Minimize this, so the lyrics have the whole height")
                .accessibilityLabel("Minimize Song Details")
            }
        }
    }

    /// A click anywhere brings the tiles back.
    private var bar: some View {
        let more = [outputName, track.displayAlbum, sourceName]
        return Button {
            LyricsRoom.give(false)
        } label: {
            HStack(spacing: 8) {
                if outputWarns {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(StudioColors(scheme).warning)
                }
                // Only what fits in full. The output's name is the last to go.
                ViewThatFits(in: .horizontal) {
                    barLine(more)
                    barLine(more.dropLast())
                    barLine(more.prefix(1))
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up")
                    .modifier(StudioDisc())
            }
            .padding(.leading, 14)
            .padding(.trailing, 7)
        }
        .buttonStyle(StudioBarStyle())
        .help(outputWarns ? outputNote : "Show the format, the output, the album and where the music plays from")
        .accessibilityLabel("Show Song Details")
        .accessibilityValue(([track.formatSummary] + more + (outputWarns ? [outputNote] : [])).joined(separator: ", "))
    }

    private func barLine(_ more: some Sequence<String>) -> some View {
        let palette = Palette(scheme)
        let format = Text(track.formatSummary)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(palette.text)
        let rest = Text(more.map { "  ·  " + $0 }.joined())
            .font(.system(size: 13))
            .foregroundStyle(palette.secondaryText)
        return Text("\(format)\(rest)")
            .lineLimit(1)
    }

    private var format: some View {
        StudioFact(label: "Format", value: track.formatSummary, detail: formatDetail)
    }

    private var outputWarns: Bool {
        player.rateNote != nil && player.switchingToRate == nil
    }

    private var outputNote: String {
        QualityLine.note(for: track, player: player)
    }

    private var outputName: String {
        let name = player.outputName.isEmpty ? player.macOutputName : player.outputName
        return name.isEmpty ? "The Mac's output" : name
    }

    private func output(hasButton: Bool = false) -> some View {
        let note = outputNote
        return StudioFact(label: "Output", value: outputName, detail: note.isEmpty || note == player.outputName ? "Where the music will play" : note,
                          warns: outputWarns, hasButton: hasButton)
    }

    private func albumTile(_ album: Album?) -> some View {
        StudioFact(label: "Album", value: track.displayAlbum, detail: track.year.flatMap { $0 > 0 ? String($0) : nil } ?? "No year in the tags",
                   help: "Go to the album", open: album.map { album in { ui.open(album: album.id) } })
    }

    private var sourceName: String {
        PlaySource.name(player.context, playlists: playlists, library: library) ?? "The queue"
    }

    private func source(hasButton: Bool = false) -> some View {
        StudioFact(label: "Playing from", value: sourceName, detail: place, hasButton: hasButton, help: "Go there", open: openSource)
    }

    /// "44.1 kHz, 16-bit, stereo"
    private var formatDetail: String {
        var parts = [Format.sampleRate(Double(track.sampleRate))]
        if track.bitDepth > 0 {
            parts.append("\(track.bitDepth)-bit")
        } else if let bitrate = track.bitrate, bitrate > 0 {
            parts.append("\(bitrate) kbps")
        }
        switch track.channels {
        case ..<1: break
        case 1: parts.append("mono")
        case 2: parts.append("stereo")
        default: parts.append("\(track.channels) channels")
        }
        return parts.joined(separator: ", ")
    }

    private var place: String {
        guard let index = player.currentIndex else { return "" }
        return "Song \((index + 1).formatted()) of \(player.entries.count.formatted())"
    }

    private var openSource: (() -> Void)? {
        switch player.context {
        case .folder(let path): { ui.open(folder: path) }
        case .playlist(let id): playlists.playlist(id: id) == nil ? nil : { ui.sidebar = .playlist(id) }
        case .album(let id): library.album(id: id) == nil ? nil : { ui.open(album: id) }
        case .artist(let id): library.artist(id: id) == nil ? nil : { ui.open(artist: id) }
        case .allSongs: { ui.sidebar = .allSongs }
        case .favorites: { ui.sidebar = .favorites }
        case .home: { ui.sidebar = .home }
        case .search, nil: nil
        }
    }
}

/// One small tile: what it is, the value, and a line about it. Some open a page.
private struct StudioFact: View {
    let label: String
    let value: String
    var detail = ""
    var warns = false
    /// Leaves room for the button in its corner.
    var hasButton = false
    var help = ""
    var open: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let palette = Palette(scheme)
        let colors = StudioColors(scheme)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let face = VStack(alignment: .leading, spacing: 2) {
            Group {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.secondaryText)
                Text(value)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
            }
            .padding(.trailing, hasButton ? 24 : 0)
            Text(detail.isEmpty ? " " : detail)
                .font(.system(size: 12))
                .foregroundStyle(warns ? colors.warning : palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(shape.fill(hovering && open != nil ? colors.tileHover : colors.tile))
        .contentShape(shape)
        if let open {
            Button(action: open) { face }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help("\(value). \(help)")
        } else {
            face
                .help(value)
                .accessibilityElement(children: .combine)
        }
    }
}

/// A sign on a small round plate, on the tiles.
private struct StudioDisc: ViewModifier {
    var isLit = false
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(isLit ? Palette(scheme).text : Palette(scheme).secondaryText)
            .frame(width: 26, height: 26)
            .background(Circle().fill(Palette(scheme).text.opacity(0.08)))
            .contentShape(Circle())
    }
}

private struct StudioDiscStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(StudioDisc(isLit: hovering))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .onHover { hovering = $0 }
    }
}

/// The tiles as one slim bar.
private struct StudioBarStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let colors = StudioColors(scheme)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        configuration.label
            .frame(height: 40)
            .background(shape.fill(hovering ? colors.tileHover : colors.tile))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .onHover { hovering = $0 }
    }
}

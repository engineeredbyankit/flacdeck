import SwiftUI

/// Now Playing in the Studio look: the lyrics, big, and what there is to know about the song in
/// tiles under them. The cover, the controls and Up Next are in the panel on the right.
struct StudioNowPlaying: View {
    let track: Track
    @Environment(AppSettings.self) private var settings
    @Environment(LyricsStore.self) private var lyrics

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            VStack(alignment: .leading, spacing: 0) {
                if settings.showLyrics {
                    StudioNowPlayingTitle(track: track, size: PageStyle.studio.titleSize)
                    LyricsPanel(track: track)
                        .environment(\.lyricSize, min(max(width * 0.038, 24), 38).rounded())
                        // The sung line grows by a tenth: room for it at the end of a long one.
                        .contentMargins(.trailing, width * 0.1, for: .scrollContent)
                        .frame(maxHeight: .infinity)
                        .mask {
                            // Lines fade out under the header and over the tiles.
                            VStack(spacing: 0) {
                                if lyrics.lyrics?.lines.isEmpty == false {
                                    Color.black
                                        .frame(height: 24)
                                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                                        .frame(height: 30)
                                }
                                Color.black
                                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                    .frame(height: 44)
                            }
                        }
                        .padding(.top, 14)
                } else {
                    // Without lyrics the song's name is the page.
                    Spacer(minLength: 0)
                    StudioNowPlayingTitle(track: track, size: min(max(width * 0.075, 40), 76).rounded())
                        .padding(.bottom, 28)
                }
                StudioSongFacts(track: track, columns: width > 960 ? 4 : 2)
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
    let track: Track
    let columns: Int
    @Environment(PlayerController.self) private var player
    @Environment(LibraryModel.self) private var library
    @Environment(PlaylistModel.self) private var playlists
    @Environment(UIState.self) private var ui

    var body: some View {
        let album = library.album(of: track)
        Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            if columns == 4 {
                GridRow {
                    format
                    output
                    albumTile(album)
                    source
                }
            } else {
                GridRow {
                    format
                    output
                }
                GridRow {
                    albumTile(album)
                    source
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var format: some View {
        StudioFact(label: "Format", value: track.formatSummary, detail: formatDetail)
    }

    private var output: some View {
        let warns = player.rateNote != nil && player.switchingToRate == nil
        let note = QualityLine.note(for: track, player: player)
        let name = player.outputName.isEmpty ? player.macOutputName : player.outputName
        return StudioFact(label: "Output", value: name.isEmpty ? "The Mac's output" : name, detail: note.isEmpty || note == player.outputName ? "Where the music will play" : note, warns: warns)
    }

    private func albumTile(_ album: Album?) -> some View {
        StudioFact(label: "Album", value: track.displayAlbum, detail: track.year.flatMap { $0 > 0 ? String($0) : nil } ?? "No year in the tags",
                   help: "Go to the album", open: album.map { album in { ui.open(album: album.id) } })
    }

    private var source: some View {
        StudioFact(label: "Playing from", value: PlaySource.name(player.context, playlists: playlists, library: library) ?? "The queue",
                   detail: place, help: "Go there", open: openSource)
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
    var help = ""
    var open: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let palette = Palette(scheme)
        let colors = StudioColors(scheme)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let face = VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.secondaryText)
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.text)
                .lineLimit(1)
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

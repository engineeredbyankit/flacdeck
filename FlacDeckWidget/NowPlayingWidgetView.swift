import AppIntents
import SwiftUI
import WidgetKit

/// The song and its controls in each size, or the playlists to shuffle.
struct NowPlayingWidgetView: View {
    let entry: NowPlayingEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground

    /// The free space around everything.
    private static let margin: CGFloat = 16

    private var look: WidgetLook { WidgetLook(scheme: scheme, mode: renderingMode, hasOwnBackground: showsBackground) }

    var body: some View {
        Group {
            if entry.showingPlaylists {
                playlistPicker
            } else {
                nowPlaying
            }
        }
        .padding(Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Over a bright picture the text keeps its edge. In one color a shadow would glow.
        .shadow(color: !look.isOneColor && look.isDark ? .black.opacity(0.3) : .clear, radius: 2, y: 0.5)
        .containerBackground(for: .widget) {
            WidgetBackground(look: look, glow: entry.glow?.color(for: scheme))
        }
        // Clicking anywhere outside the buttons brings FlacDeck's window up, also when
        // FlacDeck is already running (a plain click only woke it, without a window).
        .widgetURL(URL(string: "flacdeck://open"))
    }

    // MARK: Sizes

    @ViewBuilder
    private var nowPlaying: some View {
        switch family {
        case .systemSmall: small
        case .systemLarge: large
        case .systemExtraLarge: extraLarge
        default: medium
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                WidgetCover(image: entry.cover, side: 54, look: look)
                Spacer(minLength: 0)
                playlistsButton
            }
            VStack(alignment: .leading, spacing: 1) {
                title(13, lines: 1)
                artist(11)
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                skipButton(PreviousSongIntent(), symbol: "backward.end.fill", name: "Previous", size: 14)
                Spacer(minLength: 0)
                playButton(32)
                Spacer(minLength: 0)
                skipButton(NextSongIntent(), symbol: "forward.end.fill", name: "Next", size: 14)
            }
        }
    }

    private var medium: some View {
        HStack(spacing: 16) {
            WidgetCover(image: entry.cover, side: 132, look: look)
            VStack(alignment: .leading, spacing: 0) {
                header(title: 15, artist: 12)
                Spacer(minLength: 0)
                progress(timesBelow: true)
                controls(play: 38, skip: 15)
                    .padding(.top, 2)
            }
            .frame(height: 132)
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 16) {
                WidgetCover(image: entry.cover, side: 122, look: look)
                VStack(alignment: .leading, spacing: 0) {
                    header(title: 16, artist: 12)
                    Spacer(minLength: 0)
                    formatChip
                        .padding(.bottom, 7)
                    progress(timesBelow: true)
                }
                .frame(height: 122)
            }
            controls(play: 42, skip: 17)
                .padding(.horizontal, 10)
                .padding(.vertical, 11)
            WidgetUpNext(entry: entry, size: CGSize(width: 312, height: 137), look: look)
        }
    }

    private var extraLarge: some View {
        HStack(spacing: 22) {
            WidgetCover(image: entry.cover, side: 312, look: look)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    title(21, lines: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    playlistsButton
                }
                HStack(spacing: 10) {
                    artist(14)
                    Spacer(minLength: 0)
                    formatChip
                }
                .padding(.top, 3)
                Spacer(minLength: 0)
                progress(timesBelow: false)
                controls(play: 46, skip: 19)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                WidgetUpNext(entry: entry, size: CGSize(width: 338, height: 137), look: look)
            }
            .frame(width: 338, height: 312)
        }
    }

    // MARK: Parts

    private func title(_ size: CGFloat, lines: Int) -> some View {
        Text(entry.title)
            .font(.system(size: size, weight: .bold))
            .tracking(size > 18 ? -0.4 : -0.2)
            .foregroundStyle(look.text)
            .lineLimit(lines)
    }

    private func artist(_ size: CGFloat) -> some View {
        Text(entry.artist)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(look.secondary)
            .lineLimit(1)
    }

    /// The title and the artist, with the playlists button at the top right. A long title goes
    /// onto a second line, and the artist gets the full width under the button.
    private func header(title titleSize: CGFloat, artist artistSize: CGFloat) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    title(titleSize, lines: 1)
                    artist(artistSize)
                        .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
                playlistsButton
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 8) {
                    title(titleSize, lines: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    playlistsButton
                }
                artist(artistSize)
            }
        }
    }

    /// "FLAC 24/96", in an outline when it's hi-res, like in FlacDeck's lists.
    @ViewBuilder
    private var formatChip: some View {
        if !entry.format.isEmpty {
            Text(entry.format)
                .font(.system(size: 10, weight: entry.isHiRes ? .bold : .medium))
                .tracking(0.2)
                .foregroundStyle(entry.isHiRes ? look.text : look.secondary)
                .padding(.horizontal, entry.isHiRes ? 6 : 0)
                .padding(.vertical, 2)
                .overlay {
                    if entry.isHiRes {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(look.chipBorder, lineWidth: 1)
                    }
                }
        }
    }

    private func playButton(_ size: CGFloat) -> some View {
        let symbol = entry.isPlaying ? "pause.fill" : "play.fill"
        return Button(intent: TogglePlaybackIntent()) {
            Group {
                if look.keepsPictures {
                    ColorPicture(size: CGSize(width: size, height: size), scheme: scheme, bleed: size * 0.45) {
                        MetalDisc(diameter: size, symbol: symbol, tint: entry.accent?.color(for: scheme))
                    }
                } else {
                    // The sign cut out of a plain disc.
                    Circle()
                        .fill(.white)
                        .overlay {
                            Image(systemName: symbol)
                                .font(.system(size: size * 0.36, weight: .bold))
                                .offset(x: entry.isPlaying ? 0 : size * 0.035)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                        .frame(width: size, height: size)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.isPlaying ? "Pause" : "Play")
    }

    private func skipButton(_ intent: some AppIntent, symbol: String, name: String, size: CGFloat) -> some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .foregroundStyle(look.text)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    /// Shuffle and repeat: grey, or FlacDeck's blue while they're on.
    private func modeButton(_ intent: some AppIntent, symbol: String, isOn: Bool, name: String) -> some View {
        Button(intent: intent) {
            Group {
                if isOn, look.keepsPictures {
                    ColorPicture(size: CGSize(width: 28, height: 32), scheme: scheme) {
                        modeSymbol(symbol, look.on)
                    }
                } else {
                    modeSymbol(symbol, isOn ? look.text : look.secondary)
                        .background {
                            if isOn {
                                Circle().fill(look.brightPane).frame(width: 26, height: 26)
                            }
                        }
                }
            }
            .frame(width: 28, height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    private func modeSymbol(_ symbol: String, _ color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(color)
    }

    /// Shuffle, previous, play, next and repeat, like the player bar.
    private func controls(play: CGFloat, skip: CGFloat) -> some View {
        HStack(spacing: 0) {
            modeButton(ToggleShuffleIntent(), symbol: "shuffle", isOn: entry.shuffle, name: entry.shuffle ? "Shuffle on" : "Shuffle off")
            Spacer(minLength: 0)
            skipButton(PreviousSongIntent(), symbol: "backward.end.fill", name: "Previous", size: skip)
            Spacer(minLength: 0)
            playButton(play)
            Spacer(minLength: 0)
            skipButton(NextSongIntent(), symbol: "forward.end.fill", name: "Next", size: skip)
            Spacer(minLength: 0)
            modeButton(CycleRepeatIntent(), symbol: entry.repeatMode == "one" ? "repeat.1" : "repeat", isOn: entry.repeatMode != "off",
                       name: "Repeat \(entry.repeatMode)")
        }
    }

    private var playlistsButton: some View {
        Button(intent: ShowPlaylistsIntent()) {
            Image(systemName: "music.note.list")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(look.text)
                .frame(width: 28, height: 28)
                .background(Circle().fill(look.pane))
                .overlay(Circle().strokeBorder(look.rim, lineWidth: 0.75))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Shuffle a playlist")
    }

    // MARK: Progress

    /// The bar with the time played and the time left, below it or beside it. macOS runs all
    /// three by itself while the song plays. Clicking the bar jumps there.
    @ViewBuilder
    private func progress(timesBelow: Bool) -> some View {
        if entry.duration > 0 {
            Group {
                if timesBelow {
                    VStack(spacing: 0) {
                        bar
                        HStack(spacing: 0) {
                            timePlayed
                            timeLeft
                        }
                    }
                } else {
                    // Room for "12:34" (and "-12:34" on the right), or "1:02:03" for a song an
                    // hour or longer.
                    let width: CGFloat = entry.duration >= 3600 ? 42 : 30
                    HStack(spacing: 6) {
                        timePlayed.frame(width: width)
                        bar
                        timeLeft.frame(width: width + 4)
                    }
                }
            }
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(look.secondary)
            .lineLimit(1)
        }
    }

    private var timePlayed: some View {
        Group {
            if entry.isPlaying {
                Text(entry.startDate, style: .timer)
            } else {
                Text(Self.time(entry.position))
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var timeLeft: some View {
        Group {
            if entry.isPlaying {
                Text("-\(entry.endDate, style: .timer)")
            } else {
                Text("-" + Self.time(max(entry.duration - entry.position, 0)))
            }
        }
        .multilineTextAlignment(.trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var bar: some View {
        let color = entry.accent?.color(for: scheme) ?? look.text
        return ZStack {
            Rectangle().fill(look.track)
            if entry.isPlaying {
                if #available(macOS 26, *) {
                    // macOS draws the rest of the song in a solid grey, and widgets in one color
                    // turn that as white as the part that's played. So the bar is drawn white,
                    // its grey taken out, and what's left is a mask.
                    Rectangle().fill(color).mask {
                        movingBar
                            .tint(.white)
                            .brightness(-0.45)
                            .contrast(20)
                            .luminanceToAlpha()
                    }
                } else {
                    movingBar
                        .tint(color)
                }
            } else {
                Rectangle().fill(color)
                    .scaleEffect(x: min(max(entry.position / entry.duration, 0), 1), anchor: .leading)
            }
        }
        // As thin as FlacDeck's own bar.
        .frame(height: 4)
        .clipShape(Capsule())
        .frame(height: 14)
        .overlay {
            HStack(spacing: 0) {
                ForEach(0..<20, id: \.self) { index in
                    let fraction = (Double(index) + 0.5) / 20
                    Button(intent: SeekIntent(fraction: fraction)) {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Jump to \(Self.time(entry.duration * fraction))")
                }
            }
        }
    }

    /// A bar that macOS moves by itself while the song plays.
    private var movingBar: some View {
        ProgressView(timerInterval: entry.startDate...entry.endDate, countsDown: false) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.linear)
    }

    static func time(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        return total >= 3600
            ? String(format: "%ld:%02ld:%02ld", total / 3600, (total / 60) % 60, total % 60)
            : String(format: "%ld:%02ld", total / 60, total % 60)
    }

    // MARK: Playlists

    /// Click a playlist to play it shuffled; the widget goes back to the song.
    private var playlistPicker: some View {
        let isSmall = family == .systemSmall
        let (columns, rows, isTall) = pickerShape
        let shown = Array(entry.playlists.prefix(columns * rows))
        return VStack(alignment: .leading, spacing: isSmall ? 5 : 7) {
            HStack(spacing: 0) {
                Text(isSmall ? "Shuffle" : "Shuffle a playlist")
                    .font(.system(size: isSmall ? 13 : 15, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(look.text)
                Spacer(minLength: 0)
                Button(intent: ShowPlaylistsIntent()) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(look.text)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(look.pane))
                        .overlay(Circle().strokeBorder(look.rim, lineWidth: 0.75))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            if shown.isEmpty {
                Text("No playlists yet. Make one in FlacDeck.")
                    .font(.system(size: 12))
                    .foregroundStyle(look.secondary)
            }
            ForEach(0..<rows, id: \.self) { row in
                if row * columns < shown.count {
                    HStack(spacing: 7) {
                        ForEach(0..<columns, id: \.self) { column in
                            let index = row * columns + column
                            if index < shown.count {
                                playlistChip(shown[index], isTall: isTall)
                            } else {
                                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// Columns and rows of playlists for each size, and whether there's room for the number of
    /// songs under each name.
    private var pickerShape: (columns: Int, rows: Int, isTall: Bool) {
        switch family {
        case .systemSmall: (1, 4, false)
        case .systemLarge: entry.playlists.count <= 10 ? (2, 5, true) : (2, 8, false)
        case .systemExtraLarge: entry.playlists.count <= 15 ? (3, 5, true) : (3, 8, false)
        default: (2, 3, false)
        }
    }

    private func playlistChip(_ playlist: WidgetPlaylistItem, isTall: Bool) -> some View {
        // The playlist the music plays from: a speaker instead of the shuffle sign, and brighter.
        let playing = playlist.id == entry.playingPlaylistID
        let shape = RoundedRectangle(cornerRadius: isTall ? 12 : 9, style: .continuous)
        return Button(intent: ShufflePlaylistIntent(playlistID: Int(playlist.id))) {
            HStack(spacing: isTall ? 8 : 6) {
                Image(systemName: playing ? (entry.isPlaying ? "speaker.wave.2.fill" : "speaker.fill") : "shuffle")
                    .font(.system(size: isTall ? 12 : 10, weight: .semibold))
                    .foregroundStyle(playing ? look.text : look.secondary)
                    .frame(width: isTall ? 18 : 15)
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name)
                        .font(.system(size: 12, weight: playing ? .bold : (isTall ? .semibold : .medium)))
                        .foregroundStyle(look.text)
                    if isTall {
                        Text(playlist.count == 1 ? "1 song" : "\(playlist.count) songs")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(look.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, isTall ? 10 : 8)
            .frame(maxWidth: .infinity, minHeight: isTall ? 50 : (family == .systemSmall ? 21 : 28), alignment: .leading)
            .background(shape.fill(playing ? look.brightPane : look.pane))
            .overlay(shape.strokeBorder(look.rim, lineWidth: 0.75))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(playlist.count == 0)
        .accessibilityLabel(playing ? "\(playlist.name), playing" : playlist.name)
    }
}

/// The song's cover with FlacDeck's logo in its corner, or just the logo when there's no cover.
struct WidgetCover: View {
    let image: NSImage?
    let side: CGFloat
    let look: WidgetLook

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: side > 80 ? 12 : 9, style: .continuous)
        Group {
            if look.keepsPictures {
                ColorPicture(size: CGSize(width: side, height: side), scheme: look.scheme, bleed: 12) {
                    if image != nil {
                        picture
                            .clipShape(shape)
                            .overlay(shape.strokeBorder(look.isDark || look.isOneColor ? .white.opacity(0.14) : .black.opacity(0.08), lineWidth: 1))
                            .overlay(alignment: .bottomTrailing) {
                                let badge: CGFloat = side > 200 ? 40 : (side > 80 ? 26 : 20)
                                logo(badge)
                                    .offset(x: badge * 0.2, y: badge * 0.2)
                            }
                    } else {
                        logo(side)
                    }
                }
            } else if image != nil {
                // A photo has no transparency, so this style would draw it as a flat tile. Its
                // brightness as transparency keeps the picture recognizable.
                picture
                    .luminanceToAlpha()
                    .clipShape(shape)
            } else {
                logo(side)
                    .luminanceToAlpha()
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var picture: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: side, height: side)
        }
    }

    private func logo(_ size: CGFloat) -> some View {
        Image("Logo")
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .shadow(color: look.keepsPictures ? .black.opacity(0.45) : .clear, radius: 2, y: 1)
    }
}

/// The songs that come next on brushed silver, like on Now Playing. All of it is one picture, so
/// the silver stays silver and the names on it dark.
struct WidgetUpNext: View {
    let entry: NowPlayingEntry
    let size: CGSize
    let look: WidgetLook

    var body: some View {
        Group {
            if look.keepsPictures {
                let ink = Palette(.light, glass: true)
                ColorPicture(size: size, scheme: .light, bleed: 10) {
                    card(text: ink.text, secondary: ink.secondaryText, background: silver)
                }
            } else {
                card(text: look.text, secondary: look.secondary, background: Self.shape.fill(look.pane))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(entry.upNext.isEmpty ? "Up Next, nothing after this song" : "Up Next: " + entry.upNext.map { "\($0.title), \($0.artist)" }.joined(separator: "; "))
    }

    private static let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    private func card(text: Color, secondary: Color, background: some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Up Next")
                    .font(.system(size: 13, weight: .bold))
                    .tracking(-0.1)
                    .foregroundStyle(text)
                Spacer(minLength: 0)
                if let name = entry.playingPlaylistName {
                    Text("From \(name)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                }
            }
            .padding(.bottom, 5)
            if entry.upNext.isEmpty {
                Text(entry.duration == 0 ? "The songs that play next show up here." : entry.repeatMode == "one" ? "This song repeats." : "Nothing after this song.")
                    .font(.system(size: 12))
                    .foregroundStyle(secondary)
            }
            ForEach(entry.upNext.indices, id: \.self) { index in
                row(entry.upNext[index], text: text, secondary: secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background { background }
    }

    private var silver: some View {
        Self.shape
            .fill(LinearGradient(stops: SilverMetal.stops(onDark: look.isDark), startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                // The song's color, as a breath on the metal.
                Self.shape.fill((entry.glow?.onDark ?? .clear).opacity(look.isDark ? 0.24 : 0.20))
            }
            .overlay {
                if let grain = SilverMetal.grain {
                    Image(decorative: grain, scale: 2)
                        .resizable(resizingMode: .tile)
                        .clipShape(Self.shape)
                }
            }
            .overlay {
                Self.shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.25)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .shadow(color: .black.opacity(look.isDark ? 0.28 : 0.18), radius: 5, y: 2)
    }

    private func row(_ song: UpNextSong, text: Color, secondary: Color) -> some View {
        HStack(spacing: 9) {
            let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
            Group {
                if let cover = song.cover {
                    let picture = Image(nsImage: cover)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                    if look.keepsPictures {
                        picture
                    } else {
                        picture.luminanceToAlpha()
                    }
                } else {
                    shape.fill(secondary.opacity(0.2))
                        .overlay(Image(systemName: "music.note").font(.system(size: 11)).foregroundStyle(secondary))
                }
            }
            .frame(width: 28, height: 28)
            .clipShape(shape)
            VStack(alignment: .leading, spacing: 0) {
                Text(song.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(text)
                Text(song.artist)
                    .font(.system(size: 10.5))
                    .foregroundStyle(secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 6)
            if song.duration > 0 {
                Text(NowPlayingWidgetView.time(song.duration))
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(secondary)
            }
        }
        .frame(height: 34)
    }
}

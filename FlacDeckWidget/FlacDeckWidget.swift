import AppIntents
import AppKit
import SwiftUI
import WidgetKit

/// The desktop widget: the song FlacDeck is playing, with its controls, a progress bar you can
/// tap to jump, and a list of playlists to shuffle. FlacDeck writes the song and its look to
/// ~/Library/Application Support/FlacDeck/Widget; the widget only reads it. The buttons
/// (Shared/PlaybackIntents.swift) run inside FlacDeck, starting it if it isn't running.
@main
struct FlacDeckWidgets: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
    }
}

struct NowPlayingWidget: Widget {
    let kind = "FlacDeckNowPlaying"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("Now Playing")
        .description("The song FlacDeck is playing, with play, pause and skip, and your playlists to shuffle. Works even when FlacDeck is closed.")
        .supportedFamilies([.systemMedium, .systemSmall, .systemLarge, .systemExtraLarge])
    }
}

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let title: String
    let artist: String
    let isPlaying: Bool
    let coverData: Data?
    /// Liquid Glass, or solid black or white before macOS 26.
    let glass: Bool
    /// FlacDeck's light or dark choice; nil follows the Mac.
    let scheme: ColorScheme?
    /// The accent for dark and for light backgrounds: silver, or the song's color.
    let accentDark: Color
    let accentLight: Color
    /// The accent is the song's color, so the play button takes it instead of metal.
    let coverAccent: Bool
    let upNext: [UpNextSong]
    /// Where the song is: `position` seconds in at `positionDate`.
    let position: Double
    let duration: Double
    let positionDate: Date
    let shuffle: Bool
    let repeatMode: String
    let playlists: [WidgetPlaylistItem]
    /// The widget shows the playlist list instead of the song.
    let showingPlaylists: Bool
    /// The playlist the music plays from, if it does.
    let playingPlaylistID: Int64?

    var playingPlaylistName: String? {
        playlists.first { $0.id == playingPlaylistID }?.name
    }

    /// When the song started, as if it had played without a break.
    var startDate: Date { positionDate.addingTimeInterval(-position) }
    var endDate: Date { startDate.addingTimeInterval(max(duration, 1)) }

    /// Silver on black, graphite on silver.
    static let silverDark = Color(hex: 0xE9EBEF)
    static let silverLight = Color(hex: 0x1B1C1F)

    static let empty = NowPlayingEntry(
        date: .now, title: "Not playing", artist: "FlacDeck", isPlaying: false, coverData: nil,
        glass: true, scheme: nil, accentDark: silverDark, accentLight: silverLight, coverAccent: false, upNext: [],
        position: 0, duration: 0, positionDate: .now, shuffle: false, repeatMode: "off",
        playlists: [], showingPlaylists: false, playingPlaylistID: nil)
}

struct UpNextSong: Decodable, Hashable {
    var title: String
    var artist: String
}

struct WidgetPlaylistItem: Decodable, Hashable, Identifiable {
    var id: Int64
    var name: String
    var count: Int
}

private struct Payload: Decodable {
    var title: String
    var artist: String
    var isPlaying: Bool
    var hasCover: Bool
    var style: String?
    var appearance: String?
    var accentDark: String?
    var accentLight: String?
    var coverAccent: Bool?
    var upNext: [UpNextSong]?
    var position: Double?
    var duration: Double?
    var writtenAt: Double?
    var shuffle: Bool?
    var repeatMode: String?
    var playlists: [WidgetPlaylistItem]?
    var playlistPickedAt: Double?
    var playingPlaylistID: Int64?
}

enum SharedState {
    /// The real home folder. Inside the widget's sandbox, the home folder is its container.
    static var folder: URL {
        var home = NSHomeDirectory()
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            home = String(cString: directory)
        }
        return URL(fileURLWithPath: home)
            .appending(path: "Library/Application Support/FlacDeck/Widget", directoryHint: .isDirectory)
    }

    /// The playlist list stays up for a minute at most, and goes away once one is picked.
    static let playlistsTimeout: TimeInterval = 60

    static func load(at date: Date = .now) -> NowPlayingEntry {
        guard let data = try? Data(contentsOf: folder.appending(path: "now-playing.json")),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return .empty
        }
        let cover = payload.hasCover ? try? Data(contentsOf: folder.appending(path: "cover.jpg")) : nil
        let scheme: ColorScheme? = switch payload.appearance ?? "" {
        case "dark": .dark
        case "light": .light
        default: nil
        }
        let shownAt = WidgetUIState.playlistsShownAt
        let showing = shownAt > (payload.playlistPickedAt ?? 0) && date.timeIntervalSince1970 - shownAt < playlistsTimeout
        return NowPlayingEntry(
            date: date,
            title: payload.title,
            artist: payload.artist,
            isPlaying: payload.isPlaying,
            coverData: cover,
            glass: payload.style != "standard",
            scheme: scheme,
            accentDark: color(hex: payload.accentDark) ?? NowPlayingEntry.silverDark,
            accentLight: color(hex: payload.accentLight) ?? NowPlayingEntry.silverLight,
            coverAccent: payload.coverAccent ?? false,
            upNext: payload.upNext ?? [],
            position: payload.position ?? 0,
            duration: payload.duration ?? 0,
            positionDate: Date(timeIntervalSince1970: payload.writtenAt ?? date.timeIntervalSince1970),
            shuffle: payload.shuffle ?? false,
            repeatMode: payload.repeatMode ?? "off",
            playlists: payload.playlists ?? [],
            showingPlaylists: showing,
            playingPlaylistID: payload.playingPlaylistID
        )
    }

    /// "#RRGGBB" → Color.
    static func color(hex: String?) -> Color? {
        guard let hex, hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return Color(.sRGB,
                     red: Double((value >> 16) & 0xFF) / 255,
                     green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}

/// The widget's own state, kept in its own settings: when the playlist list was opened.
enum WidgetUIState {
    private static let key = "playlistsShownAt"

    static var playlistsShownAt: Double {
        UserDefaults.standard.double(forKey: key)
    }

    static func togglePlaylists() {
        if SharedState.load().showingPlaylists {
            UserDefaults.standard.set(0, forKey: key)
        } else {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key)
        }
    }
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(
            date: .now, title: "Song title", artist: "Artist", isPlaying: true, coverData: nil,
            glass: true, scheme: nil, accentDark: NowPlayingEntry.silverDark, accentLight: NowPlayingEntry.silverLight,
            coverAccent: false, upNext: [UpNextSong(title: "Next song", artist: "Artist"), UpNextSong(title: "Another song", artist: "Artist")],
            position: 70, duration: 240, positionDate: .now, shuffle: false, repeatMode: "off",
            playlists: [], showingPlaylists: false, playingPlaylistID: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        completion(SharedState.load())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        // FlacDeck asks WidgetKit to reload whenever the song, play state or look changes; the
        // progress bar runs on its own. An open playlist list closes itself after a minute.
        let now = Date()
        let entry = SharedState.load(at: now)
        var entries = [entry]
        if entry.showingPlaylists {
            let closeAt = Date(timeIntervalSince1970: WidgetUIState.playlistsShownAt + SharedState.playlistsTimeout)
            entries.append(SharedState.load(at: max(closeAt, now.addingTimeInterval(1))))
        }
        completion(Timeline(entries: entries, policy: .never))
    }
}

// MARK: Buttons

/// In the widget, a button only sends FlacDeck a message. macOS normally runs the buttons
/// inside FlacDeck instead (they're audio playback intents), starting it if needed.
enum WidgetCommandRunner {
    static func run(_ command: WidgetCommand) async {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.engineeredbyankit.flacdeck.widget.command"),
            object: command.message, userInfo: nil, deliverImmediately: true)
    }
}

/// Opens or closes the playlist list. It only changes the widget, so it runs in the widget.
struct ShowPlaylistsIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Playlists"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        WidgetUIState.togglePlaylists()
        return .result()
    }
}

// MARK: Views

struct NowPlayingWidgetView: View {
    let entry: NowPlayingEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var systemScheme
    /// macOS shows desktop widgets in a monochrome "vibrant" style while another app is in
    /// front (System Settings → Desktop & Dock → Widget style), and in full color otherwise.
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var scheme: ColorScheme { entry.scheme ?? systemScheme }
    private var isDark: Bool { scheme == .dark }
    private var isMonochrome: Bool { renderingMode != .fullColor }
    private var palette: Palette { Palette(scheme, glass: entry.glass) }
    private var accent: Color { isDark ? entry.accentDark : entry.accentLight }
    private var primary: Color { palette.text }
    private var secondary: Color { palette.secondaryText }
    /// Shuffle and repeat while they're on. The monochrome widget style has one color, so
    /// there "on" is full strength next to the dimmer "off".
    private var on: Color { isMonochrome ? primary : palette.on }

    var body: some View {
        Group {
            if entry.showingPlaylists {
                playlistPicker
            } else {
                nowPlaying
            }
        }
        // Over a bright picture, or a dark one in light mode, the text keeps its edge.
        .shadow(color: entry.glass && !isMonochrome ? (isDark ? .black.opacity(0.35) : .white.opacity(0.5)) : .clear, radius: 2, y: 0.5)
        .environment(\.colorScheme, scheme)
        .containerBackground(for: .widget) {
            background
        }
        // Clicking anywhere outside the buttons brings FlacDeck's window up, also when
        // FlacDeck is already running (a plain click only woke it, without a window).
        .widgetURL(URL(string: "flacdeck://open"))
    }

    // MARK: Now playing, per size

    @ViewBuilder
    private var nowPlaying: some View {
        switch family {
        case .systemSmall:
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    cover(side: 64)
                    Spacer(minLength: 0)
                    playlistsButton
                }
                songText(titleLines: 1, small: true)
                    .padding(.top, 9)
                Spacer(minLength: 4)
                HStack {
                    previousButton
                    Spacer(minLength: 0)
                    playButton(size: 36)
                    Spacer(minLength: 0)
                    nextButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .systemLarge:
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 14) {
                    cover(side: 128)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top, spacing: 6) {
                            songText(titleLines: 3, showsPlaylist: true)
                            Spacer(minLength: 0)
                            playlistsButton
                        }
                        Spacer(minLength: 6)
                        progressBar
                    }
                }
                .frame(height: 128)
                fullControls
                upNextList(rows: 3)
                Spacer(minLength: 0)
            }
        case .systemExtraLarge:
            HStack(alignment: .top, spacing: 18) {
                cover(side: 196)
                VStack(alignment: .leading, spacing: 0) {
                    songText(titleLines: 3, showsPlaylist: true)
                    Spacer(minLength: 8)
                    progressBar
                    Spacer(minLength: 10)
                    fullControls
                }
                .frame(width: 230, height: 196, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Spacer(minLength: 0)
                        playlistsButton
                    }
                    upNextList(rows: 5)
                }
            }
        default:
            HStack(spacing: 14) {
                cover(side: 128)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 6) {
                        songText(titleLines: 1)
                        Spacer(minLength: 0)
                        playlistsButton
                    }
                    Spacer(minLength: 4)
                    progressBar
                    fullControls
                        .padding(.top, 6)
                }
            }
        }
    }

    /// Clear Liquid Glass with the desktop behind it: no silver and no grey, only a light shade
    /// that keeps the text readable, and a bright edge where the glass catches the light.
    /// Before macOS 26 it's solid black or white.
    @ViewBuilder
    private var background: some View {
        if entry.glass {
            ZStack {
                clearGlass
                LinearGradient(colors: isDark
                    ? [.black.opacity(0.12), .black.opacity(0.30)]
                    : [.white.opacity(0.42), .white.opacity(0.26)], startPoint: .top, endPoint: .bottom)
                ContainerRelativeShape()
                    .strokeBorder(rim, lineWidth: 1)
            }
        } else if isDark {
            Color.black
        } else {
            LinearGradient(colors: [.white, Color(hex: 0xF0F1F3)], startPoint: .top, endPoint: .bottom)
        }
    }

    @ViewBuilder
    private var clearGlass: some View {
        if #available(macOS 26, *) {
            Color.clear
                .glassEffect(.clear, in: ContainerRelativeShape())
        }
    }

    /// The light on the edge of a piece of glass: bright at the top left, a glint at the bottom right.
    private var rim: LinearGradient {
        LinearGradient(stops: [
            .init(color: .white.opacity(isDark ? 0.55 : 0.95), location: 0),
            .init(color: .white.opacity(isDark ? 0.10 : 0.35), location: 0.4),
            .init(color: .white.opacity(isDark ? 0.06 : 0.25), location: 0.7),
            .init(color: .white.opacity(isDark ? 0.32 : 0.80), location: 1),
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// A button or playlist on the glass: a little clearer than what's around it.
    private var pane: Color {
        guard entry.glass else { return palette.field }
        return isDark ? .white.opacity(0.14) : .white.opacity(0.45)
    }

    private func songText(titleLines: Int, small: Bool = false, showsPlaylist: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(entry.title)
                .font(.system(size: small ? 13 : 14, weight: .bold))
                .foregroundStyle(primary)
                .lineLimit(titleLines)
            Text(entry.artist)
                .font(.system(size: small ? 11 : 12, weight: entry.coverAccent ? .medium : .regular))
                .foregroundStyle(entry.coverAccent ? accent : secondary)
                .lineLimit(1)
                .widgetAccentable()
            if showsPlaylist, let name = entry.playingPlaylistName {
                HStack(spacing: 4) {
                    Image(systemName: "music.note.list")
                    Text("From \(name)")
                        .lineLimit(1)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(secondary)
                .padding(.top, 3)
            }
        }
    }

    // MARK: Controls

    private var previousButton: some View {
        Button(intent: PreviousSongIntent()) {
            Image(systemName: "backward.end.fill")
                .font(.system(size: 14))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(primary)
        .accessibilityLabel("Previous")
    }

    private var nextButton: some View {
        Button(intent: NextSongIntent()) {
            Image(systemName: "forward.end.fill")
                .font(.system(size: 14))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(primary)
        .accessibilityLabel("Next")
    }

    private func playButton(size: CGFloat) -> some View {
        Button(intent: TogglePlaybackIntent()) {
            playIcon(size: size)
        }
        .buttonStyle(.plain)
        .foregroundStyle(primary)
    }

    /// Shuffle, previous, play, next and repeat, like the player bar.
    private var fullControls: some View {
        HStack(spacing: 0) {
            Button(intent: ToggleShuffleIntent()) {
                Image(systemName: "shuffle")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(entry.shuffle ? on : secondary)
                    .frame(width: 28, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(entry.shuffle ? "Shuffle on" : "Shuffle off")
            Spacer(minLength: 2)
            previousButton
            Spacer(minLength: 2)
            playButton(size: 36)
            Spacer(minLength: 2)
            nextButton
            Spacer(minLength: 2)
            Button(intent: CycleRepeatIntent()) {
                Image(systemName: entry.repeatMode == "one" ? "repeat.1" : "repeat")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(entry.repeatMode == "off" ? secondary : on)
                    .frame(width: 28, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Repeat \(entry.repeatMode)")
        }
    }

    /// A round button. In the monochrome style everything turns one
    /// color, so there it's an outlined circle, or the icon would vanish into its circle.
    @ViewBuilder
    private func playIcon(size: CGFloat) -> some View {
        let symbol = Image(systemName: entry.isPlaying ? "pause.fill" : "play.fill")
            .font(.system(size: size * 0.4, weight: .semibold))
        if isMonochrome {
            symbol
                .frame(width: size, height: size)
                .overlay(Circle().strokeBorder(lineWidth: 1.5))
        } else if entry.glass {
            // A drop of glass, in the song's color with From the cover.
            symbol
                .foregroundStyle(entry.coverAccent ? (isDark ? Color.black : .white) : primary)
                .offset(x: entry.isPlaying ? 0 : size * 0.035)
                .frame(width: size, height: size)
                .background(Circle().fill(entry.coverAccent ? AnyShapeStyle(accent) : AnyShapeStyle(isDark ? Color.white.opacity(0.22) : .white.opacity(0.60))))
                .overlay(Circle().strokeBorder(rim, lineWidth: 1))
                .contentShape(Circle())
        } else {
            MetalDisc(diameter: size,
                      symbol: entry.isPlaying ? "pause.fill" : "play.fill",
                      tint: entry.coverAccent ? accent : nil)
        }
    }

    private var playlistsButton: some View {
        Button(intent: ShowPlaylistsIntent()) {
            Image(systemName: "music.note.list")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(primary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(pane))
                .overlay(Circle().strokeBorder(rim, lineWidth: entry.glass ? 0.75 : 0))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Shuffle a playlist")
    }

    // MARK: Progress

    /// The song's progress, moving on its own while it plays. Tapping a spot jumps there.
    /// Like the app's player bar: time played, the bar, and the time left at the right end.
    /// Tapping the bar seeks there.
    private var progressBar: some View {
        let live = entry.isPlaying && entry.duration > 0
        // Room for "12:34" (and "-12:34" on the right), or "1:02:03" for a song an hour or longer.
        let labelWidth: CGFloat = entry.duration >= 3600 ? 40 : 30
        return HStack(spacing: 6) {
            Group {
                if live {
                    // macOS counts these up and down by itself between widget updates.
                    Text(entry.startDate, style: .timer)
                } else {
                    Text(time(entry.position))
                }
            }
            .multilineTextAlignment(.leading)
            .frame(width: labelWidth, alignment: .leading)
            ZStack {
                Group {
                    if live {
                        ProgressView(timerInterval: entry.startDate...entry.endDate, countsDown: false) {
                            EmptyView()
                        } currentValueLabel: {
                            EmptyView()
                        }
                    } else {
                        ProgressView(value: min(max(entry.position, 0), max(entry.duration, 1)), total: max(entry.duration, 1))
                    }
                }
                .progressViewStyle(.linear)
                .tint(barColor)
                HStack(spacing: 0) {
                    ForEach(0..<20, id: \.self) { index in
                        Button(intent: SeekIntent(fraction: (Double(index) + 0.5) / 20)) {
                            Color.clear
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: 14)
            }
            Group {
                if live {
                    Text("-\(entry.endDate, style: .timer)")
                } else {
                    Text("-" + time(max(entry.duration - entry.position, 0)))
                }
            }
            .multilineTextAlignment(.trailing)
            .frame(width: labelWidth + 4, alignment: .trailing)
        }
        .font(.system(size: 10).monospacedDigit())
        .foregroundStyle(secondary)
        .lineLimit(1)
    }

    /// The played part of the bar: white on dark glass, silver in dark, graphite in light, or the
    /// song's color with From the cover.
    private var barColor: Color {
        if entry.coverAccent {
            return accent
        }
        if entry.glass, isDark { return .white }
        return isDark ? Color(hex: 0xE9EBEF) : Color(hex: 0x2A2D32)
    }

    private func time(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        return total >= 3600
            ? String(format: "%ld:%02ld:%02ld", total / 3600, (total / 60) % 60, total % 60)
            : String(format: "%ld:%02ld", total / 60, total % 60)
    }

    // MARK: Up next and playlists

    private func upNextList(rows: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Up Next")
                .font(.caption.weight(.semibold))
                .foregroundStyle(secondary)
            if entry.upNext.isEmpty {
                Text("Nothing after this song")
                    .font(.caption)
                    .foregroundStyle(secondary)
            }
            ForEach(Array(entry.upNext.prefix(rows).enumerated()), id: \.offset) { _, song in
                VStack(alignment: .leading, spacing: 0) {
                    Text(song.title)
                        .font(.callout)
                        .foregroundStyle(primary)
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.caption)
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Tap a playlist to play it shuffled; the widget goes back to the song.
    private var playlistPicker: some View {
        let (columns, rows) = pickerShape
        let shown = Array(entry.playlists.prefix(columns * rows))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(family == .systemSmall ? "Shuffle" : "Shuffle a playlist")
                    .font(.headline)
                    .foregroundStyle(primary)
                Spacer(minLength: 0)
                Button(intent: ShowPlaylistsIntent()) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if shown.isEmpty {
                Text("No playlists yet. Make one in FlacDeck.")
                    .font(.caption)
                    .foregroundStyle(secondary)
            }
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        if index < shown.count {
                            playlistChip(shown[index])
                        } else {
                            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// Columns and rows of playlists for each size.
    private var pickerShape: (Int, Int) {
        switch family {
        case .systemSmall: (1, 4)
        case .systemLarge: (2, 7)
        case .systemExtraLarge: (3, 7)
        default: (2, 3)
        }
    }

    private func playlistChip(_ playlist: WidgetPlaylistItem) -> some View {
        // The playlist the music plays from: a speaker instead of the shuffle sign, bold
        // name and an outline.
        let playing = playlist.id == entry.playingPlaylistID
        return Button(intent: ShufflePlaylistIntent(playlistID: Int(playlist.id))) {
            HStack(spacing: 6) {
                Image(systemName: playing ? (entry.isPlaying ? "speaker.wave.2.fill" : "speaker.fill") : "shuffle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
                Text(playlist.name)
                    .font(.caption.weight(playing ? .bold : .medium))
                    .foregroundStyle(primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: family == .systemSmall ? 22 : 28, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(pane))
            .overlay {
                if entry.glass, !playing {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(rim, lineWidth: 0.75)
                }
                if playing {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(accent.opacity(0.8), lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(playlist.count == 0)
        .accessibilityLabel(playing ? "\(playlist.name), playing" : playlist.name)
    }

    // MARK: Cover

    @ViewBuilder
    private func cover(side: CGFloat) -> some View {
        let radius: CGFloat = side > 80 ? 12 : 9
        if let data = entry.coverData, let image = NSImage(data: data) {
            if renderingMode == .vibrant {
                // A photo has no transparency, so the monochrome style would draw it as a flat
                // tile. Its brightness as transparency keeps the picture recognisable.
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
                    .luminanceToAlpha()
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else {
                // In the clear and tinted widget styles the cover keeps its colors.
                Image(nsImage: image)
                    .resizable()
                    .keepsColorsWhenTinted()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(primary.opacity(0.1))
                .frame(width: side, height: side)
                .overlay {
                    Image(systemName: "music.note")
                        .foregroundStyle(primary.opacity(0.5))
                }
        }
    }
}

extension Image {
    /// The tinted widget style (macOS 15 and later) would draw the cover in the tint color.
    @ViewBuilder
    func keepsColorsWhenTinted() -> some View {
        if #available(macOS 15, *) {
            widgetAccentedRenderingMode(.fullColor)
        } else {
            self
        }
    }
}

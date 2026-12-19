import AppKit
import SwiftUI
import WidgetKit

// What the widget shows: FlacDeck writes the song, its covers and Up Next to
// ~/Library/Application Support/FlacDeck/Widget, and the widget only reads them.

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let title: String
    let artist: String
    let isPlaying: Bool
    let cover: NSImage?
    /// "FLAC 24/96". Hi-res ones get an outline.
    let format: String
    let isHiRes: Bool
    /// The song's color for dark and for light, for the play button and the progress bar. Nil with
    /// the Silver accent.
    let accent: SongColor?
    /// The same for the glass, when it takes its color from the song.
    let glow: SongColor?
    /// The next three songs at most.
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

    /// Before FlacDeck played anything, or when nothing is in the player.
    static func empty(at date: Date = .now) -> NowPlayingEntry {
        NowPlayingEntry(date: date, title: "FlacDeck", artist: "Not playing", isPlaying: false, cover: nil, format: "", isHiRes: false,
                        accent: nil, glow: nil, upNext: [], position: 0, duration: 0, positionDate: date, shuffle: false, repeatMode: "off",
                        playlists: [], showingPlaylists: false, playingPlaylistID: nil)
    }

    /// The widget gallery, before FlacDeck played anything.
    static func sample(at date: Date = .now) -> NowPlayingEntry {
        NowPlayingEntry(date: date, title: "Now Playing", artist: "Your song shows up here", isPlaying: true, cover: nil, format: "FLAC 24/96", isHiRes: true,
                        accent: nil, glow: nil,
                        upNext: (1...3).map { UpNextSong(title: $0 == 1 ? "The next song" : "Song \($0)", artist: "Artist", duration: 180 + Double($0) * 17, cover: nil) },
                        position: 70, duration: 240, positionDate: date, shuffle: false, repeatMode: "off",
                        playlists: [], showingPlaylists: false, playingPlaylistID: nil)
    }
}

/// One color that reads on dark and one that reads on light.
struct SongColor {
    let onDark: Color
    let onLight: Color

    func color(for scheme: ColorScheme) -> Color {
        scheme == .dark ? onDark : onLight
    }
}

struct UpNextSong {
    let title: String
    let artist: String
    let duration: Double
    let cover: NSImage?
}

struct WidgetPlaylistItem: Decodable, Hashable, Identifiable {
    var id: Int64
    var name: String
    var count: Int
}

private struct Payload: Decodable {
    struct Song: Decodable {
        var title: String
        var artist: String
        var duration: Double?
        var cover: String?
    }

    var title: String
    var artist: String
    var isPlaying: Bool
    var hasCover: Bool
    var path: String?
    var format: String?
    var isHiRes: Bool?
    var accentDark: String?
    var accentLight: String?
    var coverAccent: Bool?
    var glowDark: String?
    var glowLight: String?
    var upNext: [Song]?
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

    /// Nil when FlacDeck hasn't written anything yet.
    static func load(at date: Date = .now, from folder: URL = folder) -> NowPlayingEntry? {
        guard let data = try? Data(contentsOf: folder.appending(path: "now-playing.json")),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
        let shownAt = WidgetUIState.playlistsShownAt
        let showing = shownAt > (payload.playlistPickedAt ?? 0) && date.timeIntervalSince1970 - shownAt < playlistsTimeout
        let hasSong = payload.path?.isEmpty == false
        return NowPlayingEntry(
            date: date,
            title: hasSong ? payload.title : "FlacDeck",
            artist: hasSong ? payload.artist : "Not playing",
            isPlaying: payload.isPlaying,
            cover: payload.hasCover ? image("cover.jpg", in: folder) : nil,
            format: payload.format ?? "",
            isHiRes: payload.isHiRes ?? false,
            accent: payload.coverAccent == true ? songColor(payload.accentDark, payload.accentLight) : nil,
            glow: songColor(payload.glowDark, payload.glowLight),
            // Versions before 1.4 wrote five.
            upNext: (payload.upNext ?? []).prefix(3).map {
                UpNextSong(title: $0.title, artist: $0.artist, duration: $0.duration ?? 0, cover: $0.cover.flatMap { image($0, in: folder) })
            },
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

    /// Only files in the folder itself: a name never leads anywhere else.
    private static func image(_ name: String, in folder: URL) -> NSImage? {
        guard !name.contains("/"), let data = try? Data(contentsOf: folder.appending(path: name)) else { return nil }
        return NSImage(data: data)
    }

    private static func songColor(_ dark: String?, _ light: String?) -> SongColor? {
        guard let dark = color(hex: dark), let light = color(hex: light) else { return nil }
        return SongColor(onDark: dark, onLight: light)
    }

    /// "#RRGGBB" → Color.
    private static func color(hex: String?) -> Color? {
        guard let hex, hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return Color(hex: value)
    }
}

/// The widget's own state, kept in its own settings: when the playlist list was opened.
enum WidgetUIState {
    private static let key = "playlistsShownAt"

    static var playlistsShownAt: Double {
        UserDefaults.standard.double(forKey: key)
    }

    static func togglePlaylists() {
        if SharedState.load()?.showingPlaylists == true {
            UserDefaults.standard.set(0, forKey: key)
        } else {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key)
        }
    }
}

struct NowPlayingProvider: TimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry {
        .sample()
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingEntry) -> Void) {
        completion(SharedState.load() ?? (context.isPreview ? .sample() : .empty()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingEntry>) -> Void) {
        // FlacDeck asks WidgetKit to reload whenever the song, play state or look changes; the
        // progress bar runs on its own. An open playlist list closes itself after a minute.
        let now = Date()
        let entry = SharedState.load(at: now) ?? .empty(at: now)
        var entries = [entry]
        if entry.showingPlaylists {
            let closeAt = max(Date(timeIntervalSince1970: WidgetUIState.playlistsShownAt + SharedState.playlistsTimeout), now.addingTimeInterval(1))
            entries.append(SharedState.load(at: closeAt) ?? .empty(at: closeAt))
        }
        completion(Timeline(entries: entries, policy: .never))
    }
}

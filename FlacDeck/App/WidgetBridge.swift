import AppKit
import Foundation
import WidgetKit

/// What the desktop widget shows. Written as JSON next to the covers, in
/// ~/Library/Application Support/FlacDeck/Widget, which the widget is allowed to read.
nonisolated struct WidgetPayload: Codable, Equatable, Sendable {
    var title: String
    var artist: String
    var isPlaying: Bool
    var hasCover: Bool
    var path: String
    /// "FLAC 24/96", and whether that's hi-res, which gets an outline.
    var format: String
    var isHiRes: Bool
    /// The accent for dark and for light backgrounds ("#RRGGBB"): silver, or the song's
    /// color with the From the cover accent (silver again when the cover gives none).
    var accentDark: String
    var accentLight: String
    /// True when the accent is the song's color, so the play button takes it instead of metal.
    var coverAccent: Bool
    /// The song's color for dark and for light, when the glass takes its color from the song.
    var glowDark: String?
    var glowLight: String?
    /// The next few songs, for the large widget sizes.
    var upNext: [WidgetSong]
    /// Where the song was at `writtenAt`, so the widget's progress bar can run on its own.
    var position: Double
    var duration: Double
    var writtenAt: Double
    var shuffle: Bool
    /// "off", "all" or "one".
    var repeatMode: String
    /// Playlists to pick from on the widget.
    var playlists: [WidgetPlaylist]
    /// When a playlist was last picked on the widget, so it goes back to the song.
    var playlistPickedAt: Double
    /// The playlist the music plays from, if it does, for the widget to mark.
    var playingPlaylistID: Int64?
}

nonisolated struct WidgetSong: Codable, Equatable, Sendable {
    var title: String
    var artist: String
    var duration: Double
    /// The name of its small cover in the folder, when it has one.
    var cover: String?
}

nonisolated struct WidgetPlaylist: Codable, Equatable, Sendable {
    var id: Int64
    var name: String
    var count: Int
}

/// Shares the playing song (and the look) with the desktop widget and takes the widget's
/// messages. The widget's buttons normally run inside FlacDeck (see WidgetCommandRunner).
final class WidgetBridge {
    nonisolated static let kind = "FlacDeckNowPlaying"
    nonisolated static let commandName = Notification.Name("com.engineeredbyankit.flacdeck.widget.command")
    nonisolated static let folder: URL = {
        let folder = AppPaths.supportFolder.appending(path: "Widget", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private weak var player: PlayerController?
    private let settings: AppSettings
    private let theme: ThemeModel
    private let playlists: PlaylistModel
    private let library: LibraryModel
    private var playlistPickedAt: Double = 0
    private var last: WidgetPayload?
    private var reloadTask: Task<Void, Never>?
    private var coverTask: Task<Void, Never>?
    /// A cover is being made for the playing song. `coverGeneration` tells the newest one apart.
    private var coverPending = false
    private var coverGeneration = 0
    private var observer: NSObjectProtocol?
    /// The song whose cover is in cover.jpg, and the song whose cover was last looked for.
    private var coverPath: String?
    private var coverCheckedPath: String?
    /// Up Next's small covers: the file for each song, or nil inside for a song without a cover.
    private var nextCovers: [String: String?] = [:]
    private var nextTask: Task<Void, Never>?

    init(player: PlayerController, settings: AppSettings, theme: ThemeModel, playlists: PlaylistModel, library: LibraryModel) {
        self.player = player
        self.settings = settings
        self.theme = theme
        self.playlists = playlists
        self.library = library
        observer = DistributedNotificationCenter.default().addObserver(forName: Self.commandName, object: nil, queue: .main) { notification in
            let command = (notification.object as? String).flatMap(WidgetCommand.init(message:))
            MainActor.assumeIsolated {
                guard let command else { return }
                DebugLog.log("Widget message: \(command.message)")
                AppModel.shared.runWidgetCommand(command)
            }
        }
    }

    /// A playlist was picked on the widget: it goes back to showing the song.
    func playlistPicked() {
        playlistPickedAt = Date().timeIntervalSince1970
        playerChanged()
    }

    /// Called after every song change, play/pause and change of look.
    func playerChanged() {
        guard let player else { return }
        let track = player.currentTrack
        // Up Next has three rows. The covers of the songs after those are made ahead.
        let next = player.upcoming(limit: 5).map(\.track)
        let accent = theme.accentPair(settings: settings)
        let glow = settings.glassColor == .song ? theme.tint : nil
        let payload = WidgetPayload(
            title: track?.title ?? "Not playing",
            artist: track?.displayArtist ?? "FlacDeck",
            isPlaying: player.isPlaying,
            hasCover: false,
            path: track?.path ?? "",
            format: track?.formatSummary ?? "",
            isHiRes: track?.isHiRes ?? false,
            accentDark: accent.onDark.hex,
            accentLight: accent.onLight.hex,
            coverAccent: settings.usesCoverColors && theme.tint != nil,
            glowDark: glow?.onDark.hex,
            glowLight: glow?.onLight.hex,
            upNext: next.prefix(3).map {
                WidgetSong(title: $0.title, artist: $0.displayArtist, duration: $0.duration, cover: nextCovers[$0.path] ?? nil)
            },
            position: player.position,
            duration: player.duration,
            writtenAt: Date().timeIntervalSince1970,
            shuffle: player.shuffle,
            repeatMode: player.repeatMode.rawValue,
            // Only songs still in the library count, so the widget never offers a playlist
            // with nothing to play.
            playlists: playlists.playlists.map { WidgetPlaylist(id: $0.id, name: $0.name, count: playlists.tracks(in: $0.id, library: library).count) },
            playlistPickedAt: playlistPickedAt,
            playingPlaylistID: {
                if track != nil, case .playlist(let id)? = player.context {
                    return id
                }
                return nil
            }()
        )
        var compare = payload
        compare.hasCover = last?.hasCover ?? false
        compare.writtenAt = last?.writtenAt ?? 0
        // While playing, the position moves on its own; only a jump (a seek) is news.
        if let last, payload.isPlaying, last.isPlaying, payload.path == last.path {
            let expected = last.position + (payload.writtenAt - last.writtenAt)
            if abs(payload.position - expected) < 1.5 {
                compare.position = last.position
            }
        }
        makeNextCovers(for: next)
        guard compare != last else { return }

        if payload.path == coverPath {
            write(payload, hasCover: true)
        } else if payload.path == coverCheckedPath {
            // No cover for this song, or it's still on its way.
            write(payload, hasCover: false)
        } else {
            // A new song: show it right away, and its cover as soon as it's ready.
            write(payload, hasCover: false)
            coverTask?.cancel()
            let path = payload.path
            coverCheckedPath = path
            coverGeneration += 1
            let generation = coverGeneration
            coverPending = true
            coverTask = Task {
                defer {
                    if coverGeneration == generation {
                        coverPending = false
                    }
                }
                var jpeg: Data?
                if let track {
                    // The extra large widget shows it 312 points wide.
                    jpeg = await ArtworkStore.shared.cgImage(for: track, pixelSize: 624).flatMap(Self.jpeg)
                }
                guard !Task.isCancelled, last?.path == path, let jpeg else { return }
                try? jpeg.write(to: Self.folder.appending(path: "cover.jpg"), options: .atomic)
                coverPath = path
                if let current = last {
                    write(current, hasCover: true)
                }
                scheduleReload()
            }
        }
        scheduleReload()
    }

    nonisolated private static func jpeg(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    }

    /// Makes the small covers Up Next doesn't have yet and shows them, and removes the ones it
    /// doesn't need anymore.
    private func makeNextCovers(for next: [Track]) {
        let missing = next.filter { nextCovers[$0.path] == nil }
        guard !missing.isEmpty else { return }
        nextTask?.cancel()
        nextTask = Task {
            for track in missing {
                let data = await ArtworkStore.shared.cgImage(for: track, pixelSize: 96).flatMap(Self.jpeg)
                guard !Task.isCancelled else { return }
                let name = Self.fileName(for: track)
                let saved = data.flatMap { try? $0.write(to: Self.folder.appending(path: name), options: .atomic) } != nil
                nextCovers.updateValue(saved ? name : nil, forKey: track.path)
            }
            let needed = Set(next.map(\.path))
            nextCovers = nextCovers.filter { needed.contains($0.key) }
            let files = Set(nextCovers.values.compactMap(\.self))
            for file in (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path(percentEncoded: false))) ?? []
            where file.hasPrefix("next-") && !files.contains(file) {
                try? FileManager.default.removeItem(at: Self.folder.appending(path: file))
            }
            playerChanged()
        }
    }

    /// The same for a song every time, and another one when its file changes.
    nonisolated private static func fileName(for track: Track) -> String {
        let hash = "\(track.path)|\(Int(track.modifiedAt))".utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return "next-\(String(hash, radix: 16)).jpg"
    }

    /// Waits for a cover that's still being made, at most a second. Returns right away when
    /// there's none, so a widget button doesn't keep the widget waiting.
    func settle() async {
        let deadline = Date().addingTimeInterval(1)
        while coverPending, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Called as FlacDeck quits: the widget keeps the last song, paused. Its play button
    /// starts FlacDeck again.
    func appQuitting() {
        reloadTask?.cancel()
        coverTask?.cancel()
        guard var payload = last else { return }
        payload.isPlaying = false
        write(payload, hasCover: payload.hasCover)
        WidgetCenter.shared.reloadTimelines(ofKind: Self.kind)
    }

    private func write(_ payload: WidgetPayload, hasCover: Bool) {
        var written = payload
        written.hasCover = hasCover
        last = written
        if let data = try? JSONEncoder().encode(written) {
            try? data.write(to: Self.folder.appending(path: "now-playing.json"), options: .atomic)
        }
    }

    #if DEBUG
    /// A rebuilt widget replaces the old one on disk, but macOS keeps running the old widget
    /// process (and drawing the old design) until that process ends. Ending it makes macOS
    /// start the new build the next time the widget draws. Release installs don't need this.
    nonisolated static func restartWidgetProcess() {
        let killall = Process()
        killall.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killall.arguments = ["-q", "FlacDeckWidget"]
        do {
            try killall.run()
            killall.waitUntilExit()
            DebugLog.log("Widget: \(killall.terminationStatus == 0 ? "ended the old widget process" : "no widget process was running")")
        } catch {
            DebugLog.log("Widget: couldn't end the old widget process: \(error)")
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
    #endif

    /// Widgets have a reload budget, so changes in quick succession share one reload.
    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadTimelines(ofKind: Self.kind)
        }
    }
}

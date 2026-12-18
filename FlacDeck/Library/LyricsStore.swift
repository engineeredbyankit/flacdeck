import Foundation
import Observation

/// Lyrics for the playing song, and the "download lyrics for every song" job.
@Observable
final class LyricsStore {
    enum State: Equatable {
        case idle
        case loading
        case found(Lyrics)
        case missing
    }

    private(set) var state: State = .idle
    private(set) var trackPath: String?

    private(set) var batchRunning = false
    private(set) var batchDone = 0
    private(set) var batchTotal = 0
    private(set) var batchFound = 0
    private(set) var batchNote = ""
    /// Songs the last download found no lyrics for, so you can add them by hand.
    private(set) var missingTracks: [Track] = []

    @ObservationIgnored var settings: AppSettings?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var batchTask: Task<Void, Never>?

    var lyrics: Lyrics? {
        if case .found(let lyrics) = state { return lyrics }
        return nil
    }

    func show(_ track: Track?) {
        guard let track else {
            trackPath = nil
            loadTask?.cancel()
            state = .idle
            return
        }
        guard track.path != trackPath else { return }
        load(track, force: false)
    }

    /// Looks again, online too, even if lrclib.net had nothing last time.
    func searchAgain(for track: Track) {
        load(track, force: true)
    }

    private func load(_ track: Track, force: Bool) {
        trackPath = track.path
        state = .loading
        loadTask?.cancel()
        let online = (settings?.lyricsOnline ?? true) || force
        loadTask = Task {
            let found = await Task.detached(priority: .userInitiated) {
                await LyricsSource.find(for: track, online: online, force: force)
            }.value
            guard !Task.isCancelled, trackPath == track.path else { return }
            state = found.map(State.found) ?? .missing
            DebugLog.log("Lyrics for \(track.title): \(found.map { "\($0.synced ? "synced" : "plain"), \($0.lines.count) lines from \($0.source)" } ?? "none")")
        }
    }

    /// Lyrics typed or pasted in by hand (LRC with times works too). Returns them, nil if empty.
    @discardableResult
    func save(text: String, for track: Track) -> Lyrics? {
        guard let lyrics = LRCParser.parse(text, source: "Added by you") else { return nil }
        LyricsCache.write(LyricsCache.Entry(lyrics: lyrics, missedOnlineAt: nil), for: track.path)
        if trackPath == track.path {
            // A search still running for this song would put its own in place of these.
            loadTask?.cancel()
            state = .found(lyrics)
        }
        return lyrics
    }

    /// Forgets saved lyrics for the song (its own .lrc file or tags are still used).
    func forget(_ track: Track) {
        LyricsCache.remove(track.path)
        if trackPath == track.path {
            load(track, force: false)
        }
    }

    // MARK: Download for every song

    /// Songs that already have lyrics are skipped. Songs that had none are asked about again,
    /// even if lrclib.net had nothing last time, since this is an explicit request.
    /// Three songs are looked up at a time: about three times faster than one by one, and
    /// still gentle with a free service.
    func downloadAll(_ tracks: [Track]) {
        guard !batchRunning else { return }
        batchRunning = true
        batchDone = 0
        batchFound = 0
        batchTotal = tracks.count
        batchNote = "Looking…"
        let started = Date()
        batchTask = Task {
            var online = 0
            var missing: [Track] = []
            await withTaskGroup(of: (Track, Bool, Lyrics?).self) { group in
                var pending = tracks[...]
                for _ in 0..<3 {
                    guard let track = pending.popFirst() else { break }
                    group.addTask { await Self.lookUp(track) }
                }
                while let (track, hadOwn, found) = await group.next() {
                    if found != nil {
                        batchFound += 1
                    } else {
                        missing.append(track)
                        DebugLog.log("No lyrics: \(track.title) | \(track.displayArtist) | \(track.album) | \(Format.time(track.duration))")
                    }
                    if !hadOwn {
                        online += 1
                    }
                    batchDone += 1
                    batchNote = "\(batchDone) of \(batchTotal) songs, lyrics for \(batchFound)"
                    if !Task.isCancelled, let track = pending.popFirst() {
                        group.addTask { await Self.lookUp(track) }
                    }
                }
            }
            missing.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            missingTracks = missing
            batchNote = "Lyrics for \(batchFound) of \(batchDone) songs." + (missing.isEmpty ? "" : " \(missing.count) not found.")
            batchRunning = false
            DebugLog.log("Lyrics download: \(batchNote) (\(online) looked up online, \(Int(Date().timeIntervalSince(started))) s)")
            // The playing song may have just got lyrics.
            if let path = trackPath, let track = tracks.first(where: { $0.path == path }), lyrics == nil {
                load(track, force: false)
            }
        }
    }

    /// One song of the download: whether it already had lyrics, and what was found.
    nonisolated private static func lookUp(_ track: Track) async -> (Track, Bool, Lyrics?) {
        let own = LyricsCache.read(track.path)?.lyrics != nil || LyricsSource.sidecar(for: track) != nil || track.hasEmbeddedLyrics
        return (track, own, await LyricsSource.find(for: track, online: true, force: true))
    }

    func cancelDownload() {
        batchTask?.cancel()
    }

    /// Settings → Lyrics → Delete Saved Lyrics: every lyrics file FlacDeck saved goes,
    /// downloaded or pasted. Lyrics inside song files and .lrc files next to songs stay.
    func deleteAllSaved() {
        guard !batchRunning else { return }
        let removed = LyricsCache.removeAll()
        missingTracks = []
        batchNote = removed == 1 ? "Deleted 1 saved lyrics file." : "Deleted \(removed) saved lyrics files."
        DebugLog.log("Lyrics: deleted \(removed) saved files")
        // The playing song's lyrics are looked up again on the next show().
        trackPath = nil
        state = .idle
    }
}

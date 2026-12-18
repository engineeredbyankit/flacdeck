import Foundation
import GRDB
import Observation

/// What FlacDeck measured for a song without ReplayGain tags. It's kept in the library's
/// database, by the song's path; the file itself is never changed.
nonisolated struct ScannedGain: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "scannedGain"

    let path: String
    /// The file it was measured on: another size or date means it's a different one now.
    let fileSize: Int64
    let modifiedAt: Double
    let trackGain: Double
    let trackPeak: Double
    /// Nil for a song without an album.
    let albumGain: Double?
    let albumPeak: Double?

    func fits(_ track: Track) -> Bool {
        fileSize == track.fileSize && abs(modifiedAt - track.modifiedAt) <= 0.5
    }

    var replayGain: ReplayGain {
        ReplayGain(trackGain: trackGain, trackPeak: trackPeak, albumGain: albumGain, albumPeak: albumPeak)
    }
}

/// The measured gains, for any thread: the decoder thread asks when it opens a song.
nonisolated final class ScannedGains: @unchecked Sendable {
    static let shared = ScannedGains()
    private let lock = NSLock()
    private var gains: [String: ScannedGain] = [:]

    func load(_ all: [ScannedGain]) {
        lock.withLock { gains = Dictionary(all.map { ($0.path, $0) }, uniquingKeysWith: { _, last in last }) }
    }

    func add(_ new: [ScannedGain]) {
        lock.withLock { for gain in new { gains[gain.path] = gain } }
    }

    func gain(for track: Track) -> ReplayGain? {
        guard let gain = lock.withLock({ gains[track.path] }), gain.fits(track) else { return nil }
        return gain.replayGain
    }
}

/// Settings → Playback → Scan: measures the songs without ReplayGain tags in the background.
@Observable
final class ReplayGainScan {
    enum State: Equatable {
        case idle
        case looking
        case measuring(done: Int, total: Int)
        case finished(measured: Int, unreadable: Int)
    }

    private(set) var state = State.idle
    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool {
        switch state {
        case .looking, .measuring: true
        case .idle, .finished: false
        }
    }

    func start(library: LibraryModel) {
        guard !isRunning, let database = library.databaseHandle else { return }
        state = .looking
        let tracks = library.tracks
        task = Task {
            let began = Date()
            let groups = await Task.detached(priority: .utility) { Self.groups(tracks) }.value
            let total = groups.reduce(0) { $0 + $1.songs.count }
            var done = 0
            var measured = 0
            var unreadable = 0
            if total > 0, !Task.isCancelled { state = .measuring(done: 0, total: total) }
            await withTaskGroup(of: (saved: Int, failed: Int, songs: Int).self) { tasks in
                // Half the cores: the music and the rest of the Mac come first.
                var waiting = groups.makeIterator()
                func next() {
                    guard !Task.isCancelled, let group = waiting.next() else { return }
                    tasks.addTask(priority: .utility) { Self.measure(group, database: database) }
                }
                for _ in 0..<max(ProcessInfo.processInfo.activeProcessorCount / 2, 1) { next() }
                for await result in tasks {
                    done += result.songs
                    measured += result.saved
                    unreadable += result.failed
                    if !Task.isCancelled { state = .measuring(done: done, total: total) }
                    next()
                }
            }
            DebugLog.log("ReplayGain scan: \(measured) songs measured, \(unreadable) unreadable, \(Int(Date().timeIntervalSince(began))) s\(Task.isCancelled ? ", stopped" : "")")
            state = .finished(measured: measured, unreadable: unreadable)
        }
    }

    /// What's measured so far stays.
    func stop() {
        task?.cancel()
    }

    /// The songs of one album, or one song without an album.
    nonisolated private struct Group: Sendable {
        var songs: [Track] = []
        /// Paths of the ones that have no gain yet.
        var missing: Set<String> = []
        var isAlbum = false
    }

    /// The albums with a song that has neither tags nor a measured gain. All of an album's
    /// songs are measured: its gain is that of the whole album.
    nonisolated private static func groups(_ tracks: [Track]) -> [Group] {
        var groups: [String: Group] = [:]
        for track in tracks {
            if Task.isCancelled { return [] }
            let album = track.albumInFolder
            let key = album ?? track.path
            groups[key, default: Group(isAlbum: album != nil)].songs.append(track)
            if ScannedGains.shared.gain(for: track) == nil, !ReplayGain.tagged(url: track.url, cue: track.cuePart).hasGain {
                groups[key]?.missing.insert(track.path)
            }
        }
        return groups.values.filter { !$0.missing.isEmpty }.sorted { $0.songs[0].path < $1.songs[0].path }
    }

    nonisolated private static func measure(_ group: Group, database: LibraryDatabase) -> (saved: Int, failed: Int, songs: Int) {
        var results: [(track: Track, result: LoudnessMeter.Result)] = []
        var failed = 0
        for track in group.songs {
            if Task.isCancelled { return (0, 0, 0) }
            let item = PlaybackItem(entryID: UUID(), url: track.url, name: track.title, cue: track.cuePart)
            if let decoder = try? DecoderFactory.open(item),
               let result = LoudnessMeter.measure(decoder, isCancelled: { Task.isCancelled }) {
                results.append((track, result))
            } else if Task.isCancelled {
                return (0, 0, 0)
            } else {
                failed += 1
            }
        }
        let albumGain = group.isAlbum ? LoudnessMeter.gain(results.flatMap(\.result.blocks)) : nil
        let albumPeak = group.isAlbum ? results.map(\.result.peak).max() : nil
        let gains = results.filter { group.missing.contains($0.track.path) }.map { track, result in
            ScannedGain(path: track.path, fileSize: track.fileSize, modifiedAt: track.modifiedAt,
                        trackGain: LoudnessMeter.gain(result.blocks), trackPeak: max(result.peak, 1e-6),
                        albumGain: albumGain, albumPeak: albumPeak.map { max($0, 1e-6) })
        }
        do {
            try database.save(gains)
            ScannedGains.shared.add(gains)
        } catch {
            DebugLog.log("ReplayGain scan: can't save: \(error.localizedDescription)")
        }
        return (gains.count, failed, group.songs.count)
    }
}

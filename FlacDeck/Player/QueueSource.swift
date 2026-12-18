import Foundation

nonisolated enum RepeatMode: String, Codable, Sendable, CaseIterable {
    case off
    case all
    case one

    var next: RepeatMode {
        switch self {
        case .off: .all
        case .all: .one
        case .one: .off
        }
    }

    var title: String {
        switch self {
        case .off: "Off"
        case .all: "All"
        case .one: "One"
        }
    }
}

/// One slot in the play queue. The same song can be in the queue twice, so entries have their own id.
nonisolated struct QueueEntry: Identifiable, Hashable, Sendable {
    let id: UUID
    let track: Track

    init(track: Track) {
        id = UUID()
        self.track = track
    }

    var playbackItem: PlaybackItem {
        PlaybackItem(entryID: id, url: track.url, name: track.title, bitDepth: track.bitDepth, cue: track.cuePart, place: place,
                     scanned: ScannedGains.shared.gain(for: track))
    }

    private var place: AlbumPlace? {
        guard let album = track.albumInFolder, let number = track.trackNumber else { return nil }
        return AlbumPlace(album: album, disc: track.discNumber ?? 1, track: number)
    }
}

/// A thread-safe copy of the queue order for the decoder thread, which asks
/// "what comes after this entry?" a few seconds before a song ends.
nonisolated final class QueueSource: PlaybackItemProvider, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [QueueEntry] = []
    private var repeatMode: RepeatMode = .off
    private var stopAfterCurrent = false

    /// `stopAfterCurrent`: nothing follows the playing song (the sleep timer's End of Song).
    func update(entries: [QueueEntry], repeatMode: RepeatMode, stopAfterCurrent: Bool = false) {
        lock.withLock {
            self.entries = entries
            self.repeatMode = repeatMode
            self.stopAfterCurrent = stopAfterCurrent
        }
    }

    /// Songs whose file isn't there (on a drive that was unplugged) are skipped.
    func item(after entryID: UUID) -> PlaybackItem? {
        let (candidates, repeatsOne) = lock.withLock { () -> ([QueueEntry], Bool) in
            guard !stopAfterCurrent else { return ([], false) }
            guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return ([], false) }
            // A few hundred is plenty to get past the songs of an unplugged drive, without
            // copying a queue of a hundred thousand songs.
            switch repeatMode {
            case .one:
                return ([entries[index]], true)
            case .all:
                return ((1...min(entries.count, 300)).map { entries[(index + $0) % entries.count] }, false)
            case .off:
                return (Array(entries[(index + 1)...].prefix(300)), false)
            }
        }
        if repeatsOne {
            return candidates.first?.playbackItem
        }
        return candidates.first { FileManager.default.fileExists(atPath: $0.track.filePath) }?.playbackItem
    }
}

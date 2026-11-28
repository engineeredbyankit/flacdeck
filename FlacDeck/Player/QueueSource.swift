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
        PlaybackItem(entryID: id, url: track.url, name: track.title)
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

    func item(after entryID: UUID) -> PlaybackItem? {
        lock.withLock {
            guard !stopAfterCurrent else { return nil }
            guard let index = entries.firstIndex(where: { $0.id == entryID }) else { return nil }
            switch repeatMode {
            case .one:
                return entries[index].playbackItem
            case .all:
                return entries[(index + 1) % entries.count].playbackItem
            case .off:
                return index + 1 < entries.count ? entries[index + 1].playbackItem : nil
            }
        }
    }
}

import AppIntents
import Foundation

// The desktop widget's buttons. This file is in both FlacDeck and the widget.
//
// They are audio playback intents, so macOS runs them inside FlacDeck itself, and starts
// FlacDeck first if it isn't running: play then picks up the saved queue where it left off.
// Each target has its own `WidgetCommandRunner`: FlacDeck's drives the player, the widget's
// only sends FlacDeck a message (in case macOS ever runs a button in the widget).

/// What a widget button asks FlacDeck to do.
nonisolated enum WidgetCommand: Sendable, Equatable {
    case toggle
    case next
    case previous
    case shuffle
    case repeatMode
    /// Jump to this point of the song, 0 to 1.
    case seek(Double)
    /// Play this playlist shuffled.
    case playlist(Int64)

    /// The command as a short message ("seek:0.35"), for the widget-to-FlacDeck notification.
    var message: String {
        switch self {
        case .toggle: "toggle"
        case .next: "next"
        case .previous: "previous"
        case .shuffle: "shuffle"
        case .repeatMode: "repeat"
        case .seek(let fraction): "seek:\(fraction)"
        case .playlist(let id): "playlist:\(id)"
        }
    }

    init?(message: String) {
        let parts = message.split(separator: ":", maxSplits: 1).map(String.init)
        switch parts.first {
        case "toggle": self = .toggle
        case "next": self = .next
        case "previous": self = .previous
        case "shuffle": self = .shuffle
        case "repeat": self = .repeatMode
        case "seek":
            // Any app can post this message, so only a real number counts, kept between 0 and 1.
            guard parts.count == 2, let fraction = Double(parts[1]), fraction.isFinite else { return nil }
            self = .seek(min(max(fraction, 0), 1))
        case "playlist":
            guard parts.count == 2, let id = Int64(parts[1]) else { return nil }
            self = .playlist(id)
        default:
            return nil
        }
    }
}

nonisolated struct TogglePlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause"

    func perform() async throws -> some IntentResult {
        await WidgetCommandRunner.run(.toggle)
        return .result()
    }
}

nonisolated struct NextSongIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Next Song"

    func perform() async throws -> some IntentResult {
        await WidgetCommandRunner.run(.next)
        return .result()
    }
}

nonisolated struct PreviousSongIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Previous Song"

    func perform() async throws -> some IntentResult {
        await WidgetCommandRunner.run(.previous)
        return .result()
    }
}

nonisolated struct ToggleShuffleIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Shuffle On or Off"

    func perform() async throws -> some IntentResult {
        await WidgetCommandRunner.run(.shuffle)
        return .result()
    }
}

nonisolated struct CycleRepeatIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Repeat: Off, All, One"

    func perform() async throws -> some IntentResult {
        await WidgetCommandRunner.run(.repeatMode)
        return .result()
    }
}

/// The widget's progress bar is a row of these: tapping a spot on it jumps there.
/// Intents with a parameter live on the main actor: the parameter's storage isn't Sendable,
/// so it can't be nonisolated. macOS hops to the main actor to run them.
@MainActor
struct SeekIntent: AudioPlaybackIntent {
    nonisolated static let title: LocalizedStringResource = "Jump in the Song"

    @Parameter(title: "Point in the song, from 0 to 1")
    var fraction: Double

    nonisolated init() {}

    init(fraction: Double) {
        self.fraction = fraction
    }

    func perform() async throws -> some IntentResult {
        await WidgetCommandRunner.run(.seek(min(max(fraction, 0), 1)))
        return .result()
    }
}

@MainActor
struct ShufflePlaylistIntent: AudioPlaybackIntent {
    nonisolated static let title: LocalizedStringResource = "Shuffle a Playlist"

    @Parameter(title: "Playlist number")
    var playlistID: Int

    nonisolated init() {}

    init(playlistID: Int) {
        self.playlistID = playlistID
    }

    func perform() async throws -> some IntentResult {
        await WidgetCommandRunner.run(.playlist(Int64(playlistID)))
        return .result()
    }
}

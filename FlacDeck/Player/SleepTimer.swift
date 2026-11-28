import Foundation
import Observation

/// What the sleep timer waits for.
nonisolated enum SleepChoice: Hashable, Sendable {
    case minutes(Int)
    /// Until the playing song ends.
    case endOfSong

    static let presets: [SleepChoice] = [.minutes(15), .minutes(30), .minutes(45), .minutes(60), .minutes(90), .endOfSong]

    var title: String {
        switch self {
        case .minutes(let minutes):
            if minutes == 60 {
                return "1 Hour"
            }
            if minutes > 60 && minutes % 60 == 0 {
                return "\(minutes / 60) Hours"
            }
            return "\(minutes) Minutes"
        case .endOfSong:
            return "End of Song"
        }
    }
}

/// Pauses the music after a while. A set time fades the music out over its last 10 seconds,
/// then pauses; End of Song pauses when the playing song ends, with the next one ready.
@Observable
final class SleepTimer {
    /// When the music pauses, for a set time.
    private(set) var endsAt: Date?
    /// Waiting for the playing song to end.
    private(set) var waitsForSongEnd = false
    /// Bumped every second while a set time runs, so countdowns redraw.
    private(set) var tick = 0

    private let player: PlayerController
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var fading = false
    static let fadeSeconds: Double = 10

    init(player: PlayerController) {
        self.player = player
        player.onPausedAfterSong = { [weak self] in
            self?.waitsForSongEnd = false
            DebugLog.log("Sleep timer: paused at the end of the song")
        }
    }

    var isActive: Bool {
        endsAt != nil || waitsForSongEnd
    }

    /// Seconds left for a set time, nil otherwise.
    var remaining: TimeInterval? {
        _ = tick
        return endsAt.map { max($0.timeIntervalSinceNow, 0) }
    }

    /// "Pauses in 24 min", "Pauses after this song", or nil when off.
    var summary: String? {
        if waitsForSongEnd {
            return "Pauses after this song"
        }
        guard let remaining else { return nil }
        let minutes = Int((remaining / 60).rounded(.up))
        if remaining < 60 {
            return "Pauses in \(Int(remaining.rounded(.up))) s"
        }
        if minutes < 60 {
            return "Pauses in \(minutes) min"
        }
        return "Pauses in \(minutes / 60) h \(minutes % 60) min"
    }

    func start(_ choice: SleepChoice) {
        cancel()
        switch choice {
        case .minutes(let minutes):
            endsAt = Date().addingTimeInterval(Double(minutes) * 60)
            schedule(interval: 1)
            DebugLog.log("Sleep timer: \(minutes) min")
        case .endOfSong:
            waitsForSongEnd = true
            player.pauseAfterCurrentSong = true
            DebugLog.log("Sleep timer: end of the song")
        }
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        endsAt = nil
        fading = false
        if waitsForSongEnd {
            waitsForSongEnd = false
            player.pauseAfterCurrentSong = false
        }
        if player.sleepFade != 1 {
            player.sleepFade = 1
        }
    }

    #if DEBUG
    /// Debug command "sleep 0.25": a timer of a few seconds, to test the fade.
    func debugShorten(to seconds: TimeInterval) {
        guard endsAt != nil else { return }
        endsAt = Date().addingTimeInterval(seconds)
    }
    #endif

    private func schedule(interval: TimeInterval) {
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.step()
            }
        }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func step() {
        guard let endsAt else { return }
        tick += 1
        let left = endsAt.timeIntervalSinceNow
        if left <= 0 {
            if player.isPlaying {
                player.pause()
            }
            DebugLog.log("Sleep timer: paused")
            // The engine pauses before it takes the full volume back (same queue, in order).
            cancel()
        } else if left <= Self.fadeSeconds {
            if !fading {
                fading = true
                // Smooth steps for the fade.
                schedule(interval: 0.1)
            }
            let level = left / Self.fadeSeconds
            player.sleepFade = level * level
        }
    }
}

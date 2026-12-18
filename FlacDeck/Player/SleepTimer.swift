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
/// A set time is a time of music: it only counts down while music plays. Pause for ten
/// minutes and the timer has as much left as before.
@Observable
final class SleepTimer {
    /// Seconds of music left before the pause, for a set time. Counted down by `step`.
    private var secondsLeft: TimeInterval?
    /// True while a set time stands still because the music is paused.
    private(set) var isWaitingForMusic = false
    /// Waiting for the playing song to end.
    private(set) var waitsForSongEnd = false

    private let player: PlayerController
    @ObservationIgnored private var timer: Timer?
    /// When secondsLeft was last counted down. Nil while the music is paused.
    @ObservationIgnored private var countedAt: Date?
    @ObservationIgnored private var fading = false
    static let fadeSeconds: Double = 10

    init(player: PlayerController) {
        self.player = player
        player.onPausedAfterSong = { [weak self] in
            self?.waitsForSongEnd = false
            DebugLog.log("Sleep timer: paused at the end of the song")
        }
        player.onPlayingChanged = { [weak self] playing in
            self?.musicChanged(playing: playing)
        }
    }

    var isActive: Bool {
        secondsLeft != nil || waitsForSongEnd
    }

    /// Seconds of music left for a set time, nil otherwise.
    var remaining: TimeInterval? {
        secondsLeft.map { max($0, 0) }
    }

    /// "Pauses in 24 min", "Pauses after this song", or nil when off. While the music is
    /// paused: "Sleep timer: 24 min left".
    var summary: String? {
        if waitsForSongEnd {
            return "Pauses after this song"
        }
        guard let remaining else { return nil }
        let minutes = Int((remaining / 60).rounded(.up))
        let time: String
        if remaining < 60 {
            time = "\(Int(remaining.rounded(.up))) s"
        } else if minutes < 60 {
            time = "\(minutes) min"
        } else {
            time = "\(minutes / 60) h \(minutes % 60) min"
        }
        return isWaitingForMusic ? "Sleep timer: \(time) left" : "Pauses in \(time)"
    }

    func start(_ choice: SleepChoice) {
        cancel()
        switch choice {
        case .minutes(let minutes):
            secondsLeft = Double(minutes) * 60
            musicChanged(playing: player.isPlaying)
            DebugLog.log("Sleep timer: \(minutes) min" + (player.isPlaying ? "" : ", starts counting when music plays"))
        case .endOfSong:
            waitsForSongEnd = true
            player.pauseAfterCurrentSong = true
            DebugLog.log("Sleep timer: end of the song")
        }
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        secondsLeft = nil
        countedAt = nil
        isWaitingForMusic = false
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
        guard secondsLeft != nil else { return }
        secondsLeft = seconds
        if countedAt != nil {
            countedAt = Date()
        }
    }

    /// Debug command "sleep status".
    var debugStatus: String {
        guard let secondsLeft else { return waitsForSongEnd ? "end of song" : "off" }
        return String(format: "%.1f s left, %@", secondsLeft, isWaitingForMusic ? "standing still (music paused)" : "counting")
    }
    #endif

    /// The music started or stopped (PlayerController.isPlaying): a set time counts on, or
    /// stands still with what it has left. No timer runs while it stands still.
    private func musicChanged(playing: Bool) {
        guard secondsLeft != nil else { return }
        if playing {
            guard countedAt == nil else { return }
            countedAt = Date()
            isWaitingForMusic = false
            fading = false
            schedule(interval: 1)
            step()
        } else {
            guard countedAt != nil || !isWaitingForMusic else { return }
            countDown()
            countedAt = nil
            timer?.invalidate()
            timer = nil
            isWaitingForMusic = true
            if let left = secondsLeft {
                DebugLog.log(String(format: "Sleep timer: music paused, %.0f s left", left))
            }
        }
    }

    /// Takes the time since the last count off what's left.
    private func countDown() {
        guard let left = secondsLeft, let last = countedAt else { return }
        let now = Date()
        secondsLeft = left - max(now.timeIntervalSince(last), 0)
        countedAt = now
    }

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
        countDown()
        guard let left = secondsLeft, countedAt != nil else { return }
        if left <= 0 {
            // Off first, so the pause below isn't taken for the listener pausing the music.
            secondsLeft = nil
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

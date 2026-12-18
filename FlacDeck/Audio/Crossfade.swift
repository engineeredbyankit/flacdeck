import AVFoundation
import Foundation

/// Where a song is on its album. Songs that follow each other there play without a fade:
/// live albums and mixes run from one into the next.
nonisolated struct AlbumPlace: Sendable, Equatable {
    let album: String
    let disc: Int
    let track: Int

    func isFollowed(by next: AlbumPlace) -> Bool {
        album == next.album && (disc == next.disc ? next.track == track + 1 : next.disc == disc + 1 && next.track == 1)
    }
}

/// The end of one song mixed into the start of the next (Settings → Playback → Crossfade).
/// Decoder thread only, except `tail`, which is guarded by the engine's lock.
nonisolated final class Crossfade {
    /// Shorter than this isn't worth it: the songs then just follow each other.
    static let shortest = 0.5

    /// The song that's fading out, until it has.
    private(set) var tail: EngineTrack?
    let frames: Int64
    private var done: Int64 = 0
    /// Below 1 where the two songs together would go over full scale. Back to 1 over 0.3 s.
    private var limit: Float
    private let recovery: Float
    private var tailBuffer: AVAudioPCMBuffer?
    private let tailGains: UnsafeMutablePointer<Float>
    let left: UnsafeMutablePointer<Float>
    let right: UnsafeMutablePointer<Float>
    private let capacity: Int

    init(from tail: EngineTrack, frames: Int64, capacity: Int) {
        self.tail = tail
        self.frames = frames
        self.capacity = capacity
        limit = 1
        recovery = Float(1 / (0.3 * tail.decoder.sampleRate))
        tailBuffer = AVAudioPCMBuffer(pcmFormat: tail.decoder.processingFormat, frameCapacity: AVAudioFrameCount(capacity))
        tailGains = .allocate(capacity: capacity)
        left = .allocate(capacity: capacity)
        right = .allocate(capacity: capacity)
    }

    deinit {
        tailGains.deallocate()
        left.deallocate()
        right.deallocate()
    }

    /// Frames still to mix.
    var framesLeft: Int64 { frames - done }
    /// Both the fade and the limit it may have left behind are over: samples are the song's own.
    var isOver: Bool { framesLeft <= 0 && limit >= 1 }

    /// Closes the song that faded out. Under the engine's lock.
    func releaseTail() {
        tail = nil
        tailBuffer = nil
    }

    /// Mixes `count` frames of the new song with the old one into `left` and `right`, and
    /// sets `gains` (which hold the new song's ReplayGain) for them.
    func mix(newLeft: UnsafePointer<Float>, newRight: UnsafePointer<Float>, gains: UnsafeMutablePointer<Float>, count: Int) {
        guard framesLeft > 0 else {
            // After the fade: the song's own samples, only with the rest of the limit.
            left.update(from: newLeft, count: count)
            right.update(from: newRight, count: count)
            for index in 0..<count where limit < 1 {
                limit = min(limit + recovery, 1)
                gains[index] *= limit
            }
            return
        }
        var have = 0
        for index in 0..<count {
            left[index] = 0
            right[index] = 0
        }
        while have < count, let tail, let buffer = tailBuffer {
            guard let got = try? tail.decoder.read(into: buffer, frames: AVAudioFrameCount(count - have)), got > 0,
                  let channels = buffer.floatChannelData else { break }
            let oldLeft = channels[0]
            let oldRight = buffer.format.channelCount > 1 ? channels[1] : channels[0]
            tail.gain.fill(tailGains, left: oldLeft, right: oldRight, count: got)
            for index in 0..<got {
                left[have + index] = oldLeft[index] * tailGains[index]
                right[have + index] = oldRight[index] * tailGains[index]
            }
            have += got
        }
        for index in 0..<count {
            // Equal power: two different songs stay about as loud together as each alone.
            let angle = Double(done + Int64(index)) / Double(frames) * .pi / 2
            let old = Float(cos(angle))
            let new = Float(sin(angle)) * gains[index]
            let l = left[index] * old + newLeft[index] * new
            let r = right[index] * old + newRight[index] * new
            let peak = max(abs(l), abs(r))
            limit = min(limit + recovery, 1)
            if peak * limit > Float(ReplayGain.ceiling) {
                limit = Float(ReplayGain.ceiling) / peak
            }
            // Twice the sample at half the gain is the same sound, and it tells the audio
            // thread that this isn't the file's own sample, so it's dithered.
            left[index] = l * 2
            right[index] = r * 2
            gains[index] = limit / 2
        }
        done += Int64(count)
    }
}

/// Where the song that faded out is in its file, to pick it up again without the fade when
/// the queue changes before anyone heard it.
nonisolated struct FadedTail {
    let item: PlaybackItem
    let frame: Int64
    let gain: Float
}

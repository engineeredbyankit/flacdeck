import AVFoundation
import Foundation

/// Measures how loud a song is the way ReplayGain 2.0 does: ITU-R BS.1770 loudness (the one
/// streaming services and broadcasters use), K-weighted and gated.
nonisolated struct LoudnessMeter {
    /// What ReplayGain 2.0 brings every song to, in LUFS.
    static let target = -18.0

    /// The energy of each 400 ms block, one every 100 ms, and the highest sample.
    struct Result: Sendable {
        var blocks: [Double] = []
        var peak: Double = 0
    }

    private struct Filter {
        let b0, b1, b2, a1, a2: Double
        var z1 = 0.0, z2 = 0.0

        mutating func run(_ x: Double) -> Double {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }

        /// The standard gives these two for 48 kHz only. This is the analog filter behind each,
        /// so every sample rate measures the same.
        static func shelf(_ rate: Double) -> Filter {
            let k = tan(Double.pi * 1681.974450955533 / rate)
            let q = 0.7071752369554196
            let high = pow(10, 3.999843853973347 / 20)
            let band = pow(high, 0.4996667741545416)
            let a0 = 1 + k / q + k * k
            return Filter(b0: (high + band * k / q + k * k) / a0, b1: 2 * (k * k - high) / a0, b2: (high - band * k / q + k * k) / a0,
                          a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
        }

        static func highPass(_ rate: Double) -> Filter {
            let k = tan(Double.pi * 38.13547087602444 / rate)
            let q = 0.5003270373238773
            let a0 = 1 + k / q + k * k
            return Filter(b0: 1, b1: -2, b2: 1, a1: 2 * (k * k - 1) / a0, a2: (1 - k / q + k * k) / a0)
        }
    }

    /// Decodes the whole song. Nil when it can't be read or `isCancelled` says to stop.
    static func measure(_ decoder: AudioDecoder, isCancelled: () -> Bool) -> Result? {
        let rate = decoder.sampleRate
        let chunk: AVAudioFrameCount = 16_384
        guard rate > 0, let buffer = AVAudioPCMBuffer(pcmFormat: decoder.processingFormat, frameCapacity: chunk) else { return nil }
        let isMono = decoder.channelCount == 1
        // FlacDeck plays the first two channels, and one channel on both sides.
        let channels = isMono ? 1 : 2
        var shelves = [Filter](repeating: .shelf(rate), count: 2)
        var passes = [Filter](repeating: .highPass(rate), count: 2)
        let step = max(Int((rate / 10).rounded()), 1)
        var steps: [Double] = []
        var energy = 0.0
        var filled = 0
        var result = Result()
        while true {
            if isCancelled() { return nil }
            guard let frames = try? decoder.read(into: buffer, frames: chunk) else { return nil }
            guard frames > 0, let data = buffer.floatChannelData else { break }
            var start = 0
            while start < frames {
                let count = min(frames - start, step - filled)
                for channel in 0..<channels {
                    let samples = data[channel] + start
                    var shelf = shelves[channel]
                    var pass = passes[channel]
                    var sum = 0.0
                    var peak: Float = 0
                    for index in 0..<count {
                        peak = max(peak, abs(samples[index]))
                        let y = pass.run(shelf.run(Double(samples[index])))
                        sum += y * y
                    }
                    shelves[channel] = shelf
                    passes[channel] = pass
                    energy += isMono ? sum * 2 : sum
                    result.peak = max(result.peak, Double(peak))
                }
                start += count
                filled += count
                if filled == step {
                    steps.append(energy / Double(step))
                    energy = 0
                    filled = 0
                }
            }
        }
        if steps.count >= 4 {
            result.blocks = (3..<steps.count).map { (steps[$0] + steps[$0 - 1] + steps[$0 - 2] + steps[$0 - 3]) / 4 }
        } else if !steps.isEmpty {
            // Shorter than one block: what there is of it.
            result.blocks = [steps.reduce(0, +) / Double(steps.count)]
        }
        return result
    }

    /// The loudness of all `blocks` together in LUFS, nil when it's all silence. Quiet passages
    /// (10 LU under the rest) don't count.
    static func loudness(_ blocks: [Double]) -> Double? {
        func lufs(_ energy: Double) -> Double { -0.691 + 10 * log10(energy) }
        let audible = blocks.filter { $0 > 0 && lufs($0) > -70 }
        guard !audible.isEmpty else { return nil }
        let threshold = lufs(audible.reduce(0, +) / Double(audible.count)) - 10
        let loud = audible.filter { lufs($0) > threshold }
        guard !loud.isEmpty else { return nil }
        return lufs(loud.reduce(0, +) / Double(loud.count))
    }

    /// The gain in dB that brings `blocks` to the target. Silence stays as it is.
    static func gain(_ blocks: [Double]) -> Double {
        loudness(blocks).map { target - $0 } ?? 0
    }
}

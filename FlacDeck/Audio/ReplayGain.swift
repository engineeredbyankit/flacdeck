import Foundation

/// Settings → Playback → ReplayGain.
nonisolated enum ReplayGainMode: String, CaseIterable, Identifiable, Sendable {
    /// Songs play as they are. The default.
    case off
    /// Every song about as loud as the next.
    case track
    /// Albums keep their own quiet and loud songs; whole albums are evened out.
    case album

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .track: "Track"
        case .album: "Album"
        }
    }
}

/// How much to turn a song up or down, from the ReplayGain tags in its file. The tags are read
/// when the song is opened to play, so songs that were in the library before work too.
nonisolated struct ReplayGain: Sendable, Equatable {
    var trackGain: Double?
    var trackPeak: Double?
    var albumGain: Double?
    var albumPeak: Double?

    /// What's done to one song.
    struct Applied: Sendable, Equatable {
        /// In dB, after the limit below.
        var decibels: Double
        /// The same as a factor for the samples. Exactly 1 means they aren't touched.
        var factor: Float
        /// The tags asked for more than fits without clipping.
        var isLimited: Bool
    }

    /// The loudest a turned-up sample gets: a hair under full scale, room for the rounding of
    /// the peak in the tags and for the dither.
    static let ceiling = 0.9999

    init(trackGain: Double? = nil, trackPeak: Double? = nil, albumGain: Double? = nil, albumPeak: Double? = nil) {
        self.trackGain = trackGain
        self.trackPeak = trackPeak
        self.albumGain = albumGain
        self.albumPeak = albumPeak
    }

    init(tags: [CustomTags.Tag]) {
        func number(_ name: String) -> Double? {
            guard let text = tags.first(where: { $0.key.uppercased() == name })?.value else { return nil }
            // "-7.25 dB", "+1.5dB", and "-7,25 dB" from taggers that follow the system's language.
            let digits = text.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: ",", with: ".")
                .prefix { $0.isNumber || "+-.eE".contains($0) }
            guard let value = Double(digits), value.isFinite else { return nil }
            return value
        }
        trackGain = number("REPLAYGAIN_TRACK_GAIN").flatMap { abs($0) <= 100 ? $0 : nil }
        albumGain = number("REPLAYGAIN_ALBUM_GAIN").flatMap { abs($0) <= 100 ? $0 : nil }
        // Opus has tags of its own: in 1/256 dB, to -23 LUFS, where ReplayGain aims at -18.
        func opus(_ key: String) -> Double? {
            tags.first { $0.key.uppercased() == key }.flatMap { Double($0.value.trimmingCharacters(in: .whitespaces)) }.map { $0 / 256 + 5 }
        }
        trackGain = trackGain ?? opus("R128_TRACK_GAIN").flatMap { abs($0) <= 100 ? $0 : nil }
        albumGain = albumGain ?? opus("R128_ALBUM_GAIN").flatMap { abs($0) <= 100 ? $0 : nil }
        trackPeak = number("REPLAYGAIN_TRACK_PEAK").flatMap { $0 > 0 ? $0 : nil }
        albumPeak = number("REPLAYGAIN_ALBUM_PEAK").flatMap { $0 > 0 ? $0 : nil }
    }

    var hasGain: Bool { trackGain != nil || albumGain != nil }

    /// From the tags of a file, or of a CUE sheet for one of its songs.
    static func tagged(url: URL, cue: CuePart?) -> ReplayGain {
        let tags = CustomTags.read(from: url)
        return cue?.replayGain(fileTags: tags) ?? ReplayGain(tags: tags)
    }

    /// The gain for a song in `mode`, nil when it has no tags for it. A song with only one of
    /// the two gains uses the one it has.
    func applied(_ mode: ReplayGainMode) -> Applied? {
        let gain: Double?
        let peak: Double?
        switch mode {
        case .off:
            return nil
        case .track:
            gain = trackGain ?? albumGain
            peak = trackPeak ?? albumPeak
        case .album:
            gain = albumGain ?? trackGain
            peak = albumPeak ?? trackPeak
        }
        guard let gain else { return nil }
        let wanted = pow(10, gain / 20)
        // Without a peak there's no telling how much room is left, so the song isn't turned up.
        var factor = wanted
        if let peak {
            if wanted * peak > Self.ceiling, wanted > 1 || peak > 1 {
                factor = Self.ceiling / peak
            }
        } else {
            factor = min(wanted, 1)
        }
        return Applied(decibels: factor == wanted ? gain : 20 * log10(factor), factor: Float(factor), isLimited: factor < wanted)
    }
}

/// The gain of one song while it's decoded. Tags can be wrong, so every sample is checked:
/// one that would go over full scale brings the gain down from there on, instead of clipping.
/// Decoder thread only, after it's made.
nonisolated final class SongGain {
    private(set) var factor: Float
    /// Set when the tags' peak was too low and the gain came down.
    private(set) var loweredTo: Float?

    init(_ factor: Float) {
        self.factor = factor
    }

    /// Fills `gains` for the next `count` samples.
    func fill(_ gains: UnsafeMutablePointer<Float>, left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int) {
        guard factor != 1 else {
            gains.update(repeating: 1, count: count)
            return
        }
        var peak: Float = 0
        for index in 0..<count {
            peak = max(peak, abs(left[index]), abs(right[index]))
        }
        guard peak * factor > 1 else {
            gains.update(repeating: factor, count: count)
            return
        }
        let lower = Float(ReplayGain.ceiling) / peak
        let first = (0..<count).first { max(abs(left[$0]), abs(right[$0])) * factor > 1 } ?? 0
        // Slide down to the new gain before the first sample that's too loud.
        let change = first > 0 ? (lower - factor) / Float(first) : 0
        for index in 0..<count {
            gains[index] = index < first ? factor + change * Float(index) : lower
        }
        factor = lower
        loweredTo = lower
    }
}

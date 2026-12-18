import Atomics
import Foundation

/// Settings → Equalizer: on or off, the gain of each band, and bass and treble, in dB. Off by default.
nonisolated struct EqualizerSettings: Sendable, Equatable {
    static let frequencies: [Double] = [31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let labels = ["31", "62", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]
    static let range: ClosedRange<Double> = -12...12
    static let flat = [Double](repeating: 0, count: frequencies.count)

    /// Every filter: the bands, then bass (everything below about 100 Hz) and treble (above
    /// about 8 kHz).
    static let filters: [(kind: Biquad.Kind, frequency: Double)] =
        frequencies.map { (.band, $0) } + [(.lowShelf, 100), (.highShelf, 8000)]

    var isOn = false
    var bands = EqualizerSettings.flat
    var bass = 0.0
    var treble = 0.0

    /// The gain of each of `filters`.
    var gains: [Double] { bands + [bass, treble] }

    /// True when it changes the music: on, with anything that isn't at 0.
    var isActive: Bool { isOn && gains.contains { $0 != 0 } }

    /// The preset it's at, nil when something was moved by hand. Your own come first.
    func preset(among own: [EqualizerPreset]) -> EqualizerPreset? {
        (own + EqualizerPreset.normal + EqualizerPreset.popular).first { $0.bands == bands && $0.bass == bass && $0.treble == treble }
    }

    mutating func use(_ preset: EqualizerPreset) {
        bands = preset.bands
        bass = preset.bass
        treble = preset.treble
    }

    /// How far the music is turned down, in dB, so the loudest boost still fits: the highest
    /// point of the bands together (two neighbors at +6 add up to more than 6).
    func headroom(sampleRate: Double) -> Double {
        isActive ? peak(sampleRate: sampleRate) : 0
    }

    /// The highest point of the curve, also while it's off.
    func peak(sampleRate: Double) -> Double {
        guard sampleRate > 0 else { return 0 }
        let filters = curve(sampleRate: sampleRate)
        var highest = 0.0
        for step in 0...400 {
            let frequency = 16 * pow(1250, Double(step) / 400)      // 16 Hz to 20 kHz
            guard frequency < sampleRate / 2 else { break }
            highest = max(highest, filters.reduce(0) { $0 + $1.decibels(at: frequency, sampleRate: sampleRate) })
        }
        return highest
    }

    /// The filters that do something. Their decibels at a frequency, added up, are the curve.
    func curve(sampleRate: Double) -> [Biquad] {
        zip(Self.filters, gains).compactMap { filter, gain in
            guard gain != 0, Biquad.works(at: filter.frequency, sampleRate: sampleRate) else { return nil }
            return Biquad(filter.kind, frequency: filter.frequency, sampleRate: sampleRate).with(decibels: gain)
        }
    }
}

/// One filter: a band one octave wide, or a shelf that lifts everything below or above its
/// frequency (the usual ones from Robert Bristow-Johnson's Audio EQ Cookbook). Doubles, since
/// the low bands need the precision at high sample rates.
nonisolated struct Biquad {
    enum Kind {
        case band, lowShelf, highShelf
    }

    private let kind: Kind
    private let cosine: Double
    private let alpha: Double
    private(set) var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

    /// A band near or above half the sample rate has nothing to work on.
    static func works(at frequency: Double, sampleRate: Double) -> Bool { frequency < sampleRate * 0.45 }

    /// Starts at 0 dB. `q` is how narrow it is, nil for FlacDeck's own.
    init(_ kind: Kind, frequency: Double, sampleRate: Double, q: Double? = nil) {
        let w = 2 * Double.pi * frequency / sampleRate
        self.kind = kind
        cosine = cos(w)
        // Bands: Q = √2, one octave. Shelves: Q = 1/√2, the steepest without a bump.
        alpha = sin(w) / (2 * (q ?? (kind == .band ? 2.0 : 0.5).squareRoot()))
        set(decibels: 0)
    }

    mutating func set(decibels: Double) {
        let a = pow(10, decibels / 40)
        guard kind == .band else {
            // The high shelf is the low one mirrored.
            let side = kind == .lowShelf ? 1.0 : -1.0
            let slope = 2 * a.squareRoot() * alpha
            let up = a + 1
            let down = side * (a - 1)
            let scale = 1 / (up + down * cosine + slope)
            b0 = a * (up - down * cosine + slope) * scale
            b1 = side * 2 * a * ((a - 1) - side * up * cosine) * scale
            b2 = a * (up - down * cosine - slope) * scale
            a1 = -side * 2 * ((a - 1) + side * up * cosine) * scale
            a2 = (up + down * cosine - slope) * scale
            return
        }
        let scale = 1 / (1 + alpha / a)
        b0 = (1 + alpha * a) * scale
        b1 = -2 * cosine * scale
        b2 = (1 - alpha * a) * scale
        a1 = b1
        a2 = (1 - alpha / a) * scale
    }

    func with(decibels: Double) -> Biquad {
        var copy = self
        copy.set(decibels: decibels)
        return copy
    }

    func decibels(at frequency: Double, sampleRate: Double) -> Double {
        let w = 2 * Double.pi * frequency / sampleRate
        func power(_ c0: Double, _ c1: Double, _ c2: Double) -> Double {
            let real = c0 + c1 * cos(w) + c2 * cos(2 * w)
            let imaginary = c1 * sin(w) + c2 * sin(2 * w)
            return real * real + imaginary * imaginary
        }
        return 10 * log10(power(b0, b1, b2) / power(1, a1, a2))
    }
}

/// Runs the equalizer on the audio thread. Settings come in through atomics, and each band
/// glides to its new gain, so moving a slider or turning it on and off doesn't click. Once
/// everything is back at 0 the samples pass through untouched again.
nonisolated final class EqualizerProcessor: @unchecked Sendable {
    private static let count = EqualizerSettings.filters.count
    private static let blockSize = 64

    private struct Band {
        var filter: Biquad
        let works: Bool
        var gain = 0.0
        var target = 0.0
        // What each channel's filter remembers.
        var l1 = 0.0, l2 = 0.0, r1 = 0.0, r2 = 0.0
        var isRunning = false
    }

    // Written by the control queue.
    private let targets = UnsafeMutablePointer<UnsafeAtomic<UInt64>>.allocate(capacity: EqualizerProcessor.count)
    private let targetHeadroom = UnsafeAtomic<UInt64>.create(0)
    private let version = UnsafeAtomic<Int>.create(0)

    // Audio thread only.
    private let bands: UnsafeMutablePointer<Band>
    private var seen = 0
    private var headroom = 0.0
    private var headroomTarget = 0.0
    private var level = 1.0
    /// Below 1 for a moment when a peak would still go over full scale.
    private var limit = 1.0
    private let glideStep: Double
    private let recovery: Double
    private var isRunning = false

    init(sampleRate: Double) {
        bands = .allocate(capacity: Self.count)
        for index in 0..<Self.count {
            let (kind, frequency) = EqualizerSettings.filters[index]
            (bands + index).initialize(to: Band(filter: Biquad(kind, frequency: frequency, sampleRate: sampleRate),
                                               works: Biquad.works(at: frequency, sampleRate: sampleRate)))
            (targets + index).initialize(to: UnsafeAtomic<UInt64>.create(0))
        }
        // dB per block: the whole way from -12 to 12 takes about 70 ms at any sample rate.
        glideStep = 24 / (0.07 * sampleRate / Double(Self.blockSize))
        recovery = 1 / (0.3 * sampleRate)
    }

    deinit {
        for index in 0..<Self.count {
            targets[index].destroy()
        }
        targets.deallocate()
        bands.deallocate()
        targetHeadroom.destroy()
        version.destroy()
    }

    /// Control queue.
    func set(_ settings: EqualizerSettings, sampleRate: Double) {
        let gains = settings.gains
        for index in 0..<Self.count {
            let gain = settings.isOn && index < gains.count ? gains[index] : 0
            targets[index].store(gain.bitPattern, ordering: .relaxed)
        }
        targetHeadroom.store(settings.headroom(sampleRate: sampleRate).bitPattern, ordering: .relaxed)
        version.wrappingIncrement(ordering: .releasing)
    }

    /// Audio thread: the song starts or jumps, so what the filters remember is from elsewhere.
    func forget() {
        for index in 0..<Self.count {
            bands[index].l1 = 0; bands[index].l2 = 0; bands[index].r1 = 0; bands[index].r2 = 0
        }
        limit = 1
    }

    /// Audio thread. Returns false when the samples weren't touched. `gains` are what the
    /// frames are multiplied with afterwards (ReplayGain), so peaks are judged after it.
    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, gains: UnsafePointer<Float>, frameCount: Int) -> Bool {
        let current = version.load(ordering: .acquiring)
        if current != seen {
            let isFirst = seen == 0
            seen = current
            headroomTarget = Double(bitPattern: targetHeadroom.load(ordering: .relaxed))
            for index in 0..<Self.count {
                bands[index].target = bands[index].works ? Double(bitPattern: targets[index].load(ordering: .relaxed)) : 0
                if isFirst {
                    // A new audio graph (a song at another sample rate) starts where it should be.
                    bands[index].gain = bands[index].target
                    bands[index].filter.set(decibels: bands[index].gain)
                    bands[index].isRunning = bands[index].gain != 0
                }
            }
            if isFirst {
                headroom = headroomTarget
                level = pow(10, -headroom / 20)
            }
            isRunning = needsToRun
        }
        guard isRunning else { return false }
        var start = 0
        while start < frameCount {
            let count = min(Self.blockSize, frameCount - start)
            block(left + start, right + start, gains + start, count)
            start += count
        }
        // All the way back to 0: untouched from the next buffer on.
        isRunning = needsToRun
        return true
    }

    private var needsToRun: Bool {
        headroom != 0 || headroomTarget != 0 || limit < 1 || (0..<Self.count).contains { bands[$0].isRunning || bands[$0].target != 0 }
    }

    private func block(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ gains: UnsafePointer<Float>, _ count: Int) {
        let levelBefore = level
        if headroom != headroomTarget {
            headroom = step(headroom, to: headroomTarget)
            level = pow(10, -headroom / 20)
        }
        let levelChange = (level - levelBefore) / Double(count)
        // In one Double per sample all the way through the bands, rounded once at the end.
        withUnsafeTemporaryAllocation(of: Double.self, capacity: count * 2) { buffer in
            let l = buffer.baseAddress!
            let r = l + count
            for index in 0..<count {
                l[index] = Double(left[index])
                r[index] = Double(right[index])
            }
            for index in 0..<Self.count {
                let band = bands + index
                let before = band.pointee.filter
                let isGliding = band.pointee.gain != band.pointee.target
                if isGliding {
                    band.pointee.gain = step(band.pointee.gain, to: band.pointee.target)
                    band.pointee.filter.set(decibels: band.pointee.gain)
                    band.pointee.isRunning = true
                }
                guard band.pointee.isRunning else { continue }
                if isGliding {
                    glide(band, from: before, l, r, count)
                } else {
                    run(band, l, r, count)
                }
            }
            var gainNow = levelBefore
            for index in 0..<count {
                gainNow += levelChange
                let a = l[index] * gainNow
                let b = r[index] * gainNow
                let peak = max(abs(a), abs(b)) * Double(gains[index])
                // The headroom covers every steady tone. A rare sharp peak can still go over:
                // then the level drops for it at once and comes back over 0.3 s.
                limit = min(limit + recovery, 1)
                if peak * limit > ReplayGain.ceiling {
                    limit = ReplayGain.ceiling / peak
                }
                left[index] = Float(a * limit)
                right[index] = Float(b * limit)
            }
        }
    }

    private func run(_ band: UnsafeMutablePointer<Band>, _ l: UnsafeMutablePointer<Double>, _ r: UnsafeMutablePointer<Double>, _ count: Int) {
        let filter = band.pointee.filter
        let (b0, b1, b2, a1, a2) = (filter.b0, filter.b1, filter.b2, filter.a1, filter.a2)
        var (l1, l2, r1, r2) = (band.pointee.l1, band.pointee.l2, band.pointee.r1, band.pointee.r2)
        for index in 0..<count {
            let x = l[index]
            let y = b0 * x + l1
            l1 = b1 * x - a1 * y + l2
            l2 = b2 * x - a2 * y
            l[index] = y
            let u = r[index]
            let v = b0 * u + r1
            r1 = b1 * u - a1 * v + r2
            r2 = b2 * u - a2 * v
            r[index] = v
        }
        if band.pointee.gain == 0, band.pointee.target == 0, max(abs(l1), abs(l2), abs(r1), abs(r2)) < 1e-7 {
            // At 0 dB the filter changes nothing once it has let go of what it remembered.
            (l1, l2, r1, r2) = (0, 0, 0, 0)
            band.pointee.isRunning = false
        }
        band.pointee.l1 = l1; band.pointee.l2 = l2; band.pointee.r1 = r1; band.pointee.r2 = r2
    }

    /// Like `run`, with the filter going from how it was to how it is now a bit on every
    /// sample. Changed once per block it would buzz faintly while a fader or knob moves.
    private func glide(_ band: UnsafeMutablePointer<Band>, from: Biquad, _ l: UnsafeMutablePointer<Double>, _ r: UnsafeMutablePointer<Double>, _ count: Int) {
        let to = band.pointee.filter
        let part = 1 / Double(count)
        var (b0, b1, b2, a1, a2) = (from.b0, from.b1, from.b2, from.a1, from.a2)
        let (d0, d1, d2, e1, e2) = ((to.b0 - b0) * part, (to.b1 - b1) * part, (to.b2 - b2) * part, (to.a1 - a1) * part, (to.a2 - a2) * part)
        var (l1, l2, r1, r2) = (band.pointee.l1, band.pointee.l2, band.pointee.r1, band.pointee.r2)
        for index in 0..<count {
            b0 += d0; b1 += d1; b2 += d2; a1 += e1; a2 += e2
            let x = l[index]
            let y = b0 * x + l1
            l1 = b1 * x - a1 * y + l2
            l2 = b2 * x - a2 * y
            l[index] = y
            let u = r[index]
            let v = b0 * u + r1
            r1 = b1 * u - a1 * v + r2
            r2 = b2 * u - a2 * v
            r[index] = v
        }
        band.pointee.l1 = l1; band.pointee.l2 = l2; band.pointee.r1 = r1; band.pointee.r2 = r2
    }

    private func step(_ value: Double, to target: Double) -> Double {
        abs(target - value) <= glideStep ? target : value + (target > value ? glideStep : -glideStep)
    }
}

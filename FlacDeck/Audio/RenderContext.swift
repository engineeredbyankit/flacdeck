import Atomics
import AudioToolbox
import Foundation

/// Everything the audio thread touches. It copies samples from the ring buffer to the
/// output untouched; the exceptions are a short fade (8 ms) when playback is paused,
/// resumed or seeked, so those moments don't click, the volume when it's below 100%, a song's
/// ReplayGain and the equalizer when those are on. All of it is dithered once, at the end.
///
/// A volume below 100% (or a gain) changes the samples, and the result no longer fits the bits the output
/// keeps (16 or 24). Cutting those extra bits off adds distortion that follows the music,
/// mostly heard on quiet parts. So the turned-down samples are dithered: a little noise (TPDF,
/// one step of the output's bit depth each way) goes in before they're rounded to the output's
/// steps, which turns that distortion into a steady, very quiet hiss. At 100% without a gain nothing is added.
nonisolated final class RenderContext: @unchecked Sendable {
    enum Request: Int {
        case idle = 0
        case fadeIn = 1
        case fadeOut = 2
        /// Play at full level right away (a song starting from its first sample).
        case unity = 3
        /// Output silence without reading.
        case hold = 4
    }

    let ring: PCMRingBuffer
    /// Frames of silence played because the decoder fell behind. Only grows.
    let underrunFrames = UnsafeAtomic<Int>.create(0)
    private let pendingRequest = UnsafeAtomic<Int>.create(0)
    private let heldFlag = UnsafeAtomic<Bool>.create(true)
    /// The volume as the bits of a Float. At 1 the samples pass through untouched.
    private let volumeBits = UnsafeAtomic<UInt32>.create(Float(1).bitPattern)
    /// The bits the output keeps, for the dither: 16 or 24. 0 turns the dither off: not known,
    /// an output that takes floats, or a 32-bit one (a Float sample has no bits beyond 24, so
    /// nothing is cut off).
    private let ditherBits = UnsafeAtomic<Int>.create(0)
    private let fadeStep: Float

    // Audio-thread-only state.
    private var gain: Float = 0
    private var step: Float = 0
    private var isHeld = true
    private var appliedVolume: Float = 1
    /// The gains of the frames being played (see PCMRingBuffer).
    private let gains: UnsafeMutablePointer<Float>
    private static let gainCapacity = 65_536
    /// Settings → Equalizer. Does nothing while it's off.
    private let equalizer: EqualizerProcessor
    private let sampleRate: Double
    /// The dither's random numbers (a 64-bit LCG, the top bits are used).
    private var randomState: UInt64 = 0x9E37_79B9_7F4A_7C15

    init(ring: PCMRingBuffer, sampleRate: Double) {
        self.ring = ring
        self.sampleRate = sampleRate
        equalizer = EqualizerProcessor(sampleRate: sampleRate)
        fadeStep = Float(1.0 / max(sampleRate * 0.008, 1))
        gains = .allocate(capacity: Self.gainCapacity)
        gains.initialize(repeating: 1, count: Self.gainCapacity)
    }

    deinit {
        gains.deallocate()
        underrunFrames.destroy()
        pendingRequest.destroy()
        heldFlag.destroy()
        volumeBits.destroy()
        ditherBits.destroy()
    }

    /// Any thread. 0 is silent, 1 plays the file as it is.
    func setVolume(_ volume: Float) {
        volumeBits.store(min(max(volume, 0), 1).bitPattern, ordering: .releasing)
    }

    /// Any thread. The bits the output keeps (its physical format), so turned-down samples are
    /// dithered to that depth. Only 1 to 24 dither: see ditherBits.
    func setOutputBits(_ bits: Int) {
        ditherBits.store((1...24).contains(bits) ? bits : 0, ordering: .releasing)
    }

    /// Any thread but the audio one.
    func setEqualizer(_ settings: EqualizerSettings) {
        equalizer.set(settings, sampleRate: sampleRate)
    }

    /// The bit depth the dither works at right now, 0 when it's off.
    var outputBitsForDither: Int { ditherBits.load(ordering: .acquiring) }

    /// True once a fade-out has finished (or before playback ever started).
    var isSilent: Bool { heldFlag.load(ordering: .acquiring) }

    func send(_ request: Request) {
        pendingRequest.store(request.rawValue, ordering: .releasing)
    }

    func render(frameCount: Int, buffers: UnsafeMutablePointer<AudioBufferList>, isSilence: UnsafeMutablePointer<ObjCBool>) -> OSStatus {
        let list = UnsafeMutableAudioBufferListPointer(buffers)
        guard list.count >= 2,
              let left = list[0].mData?.assumingMemoryBound(to: Float.self),
              let right = list[1].mData?.assumingMemoryBound(to: Float.self) else {
            for buffer in list {
                if let data = buffer.mData {
                    memset(data, 0, Int(buffer.mDataByteSize))
                }
            }
            isSilence.pointee = true
            return noErr
        }

        let request = Request(rawValue: pendingRequest.exchange(0, ordering: .acquiringAndReleasing)) ?? Request.idle
        switch request {
        case .fadeIn:
            gain = 0
            step = fadeStep
            setHeld(false)
            equalizer.forget()
        case .fadeOut:
            if !isHeld {
                step = -fadeStep
            }
        case .unity:
            gain = 1
            step = 0
            setHeld(false)
            equalizer.forget()
        case .hold:
            gain = 0
            step = 0
            setHeld(true)
        case .idle:
            break
        }

        if isHeld {
            left.update(repeating: 0, count: frameCount)
            right.update(repeating: 0, count: frameCount)
            isSilence.pointee = true
            return noErr
        }

        // Core Audio asks for a few thousand frames at most, far less than the gains hold.
        let got = ring.read(left: left, right: right, gains: gains, count: min(frameCount, Self.gainCapacity))
        if got < frameCount {
            (left + got).update(repeating: 0, count: frameCount - got)
            (right + got).update(repeating: 0, count: frameCount - got)
            if !ring.isProducerFinished {
                underrunFrames.wrappingIncrement(by: frameCount - got, ordering: .relaxed)
            }
        }

        if step != 0 {
            for index in 0..<frameCount {
                gain = min(max(gain + step, 0), 1)
                left[index] *= gain
                right[index] *= gain
            }
            if step > 0 && gain >= 1 {
                step = 0
            } else if step < 0 && gain <= 0 {
                step = 0
                setHeld(true)
            }
        }

        // The tail past the song's last frame has no gain of its own.
        if got < frameCount, frameCount <= Self.gainCapacity {
            (gains + got).update(repeating: 1, count: frameCount - got)
        }
        let equalized = frameCount <= Self.gainCapacity && equalizer.process(left: left, right: right, gains: gains, frameCount: frameCount)

        // Volume: untouched at 100%. A change ramps across this buffer, so it doesn't click.
        let volume = Float(bitPattern: volumeBits.load(ordering: .acquiring))
        applyVolume(volume, gains: gains, gainCount: got, equalized: equalized, left: left, right: right, frameCount: frameCount)
        #if DEBUG
        DebugCapture.shared.append(left: left, right: right, count: frameCount)
        if DebugCapture.shared.isSilent.load(ordering: .relaxed) {
            left.update(repeating: 0, count: frameCount)
            right.update(repeating: 0, count: frameCount)
        }
        #endif
        return noErr
    }

    /// Turns `frameCount` samples down to `volume`, ramping from the last buffer's volume, and
    /// dithers them to the output's bit depth. At 100% (and not ramping) it touches nothing.
    /// `equalized` samples are dithered at 100% too: the equalizer changed them.
    /// The first `gainCount` frames also get their own gain from `gains`; frames with a gain of
    /// 1 at 100% stay untouched, also when the song next to them in the same buffer has one.
    /// Audio thread; also called by the debug command that checks the dither.
    func applyVolume(_ volume: Float, gains: UnsafePointer<Float>? = nil, gainCount: Int = 0, equalized: Bool = false,
                     left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frameCount: Int) {
        let ramping = volume != appliedVolume
        var gained = 0
        if let gains {
            for index in 0..<min(gainCount, frameCount) where gains[index] != 1 {
                gained = min(gainCount, frameCount)
                break
            }
        }
        guard ramping || volume < 1 || gained > 0 || equalized else { return }
        let plain = !ramping && volume == 1 && !equalized
        let start = appliedVolume
        let change = ramping ? (volume - appliedVolume) / Float(max(frameCount, 1)) : 0
        appliedVolume = volume
        let bits = ditherBits.load(ordering: .acquiring)
        // Muted and staying muted: every sample is zero, and silence stays silence.
        guard bits > 0, ramping || volume > 0 else {
            if ramping {
                var level = start
                for index in 0..<frameCount {
                    level += change
                    let factor = index < gained ? level * gains![index] : level
                    left[index] *= factor
                    right[index] *= factor
                }
            } else {
                for index in 0..<frameCount {
                    let factor = index < gained ? volume * gains![index] : volume
                    left[index] *= factor
                    right[index] *= factor
                }
            }
            return
        }

        // The volume and the dither in one step, in Double so the noise isn't lost in a Float's
        // rounding: sample × volume, in steps of the output's bit depth, plus triangular noise
        // of up to one step each way (the difference of two random numbers), rounded to a whole
        // step. Whole steps of 16 or 24 bits fit a Float exactly, so the output gets exactly them.
        let steps = Double(1 << (bits - 1))
        let perStep = 1 / steps
        let top = steps - 1
        var state = randomState
        var level = Double(start)
        let levelChange = Double(change)
        let unit = 1.0 / 16_777_216.0
        for index in 0..<frameCount {
            level += levelChange
            let gain = index < gained ? gains![index] : 1
            if plain && gain == 1 { continue }
            let factor = level * Double(gain)
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let a = Double(state >> 40) * unit
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let b = Double(state >> 40) * unit
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let c = Double(state >> 40) * unit
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let d = Double(state >> 40) * unit
            let l = (Double(left[index]) * factor * steps + (a - b)).rounded()
            let r = (Double(right[index]) * factor * steps + (c - d)).rounded()
            left[index] = Float(min(max(l, -steps), top) * perStep)
            right[index] = Float(min(max(r, -steps), top) * perStep)
        }
        randomState = state
    }

    private func setHeld(_ value: Bool) {
        isHeld = value
        heldFlag.store(value, ordering: .releasing)
    }
}

#if DEBUG
/// Records exactly what FlacDeck hands to the output, so tests can compare it with the file.
/// Debug builds only: the `capture` command starts it and writes it as raw stereo floats.
nonisolated final class DebugCapture: @unchecked Sendable {
    static let shared = DebugCapture()
    private static let capacity = 192_000 * 30
    private let samples = UnsafeMutablePointer<Float>.allocate(capacity: DebugCapture.capacity * 2)
    private let count = ManagedAtomic<Int>(0)
    private let isOn = ManagedAtomic<Bool>(false)
    /// `silent on`: everything runs as usual, but the output gets silence, for tests nobody wants to hear.
    let isSilent = ManagedAtomic<Bool>(false)

    func setSilent(_ silent: Bool) {
        isSilent.store(silent, ordering: .relaxed)
    }

    func start() {
        count.store(0, ordering: .releasing)
        isOn.store(true, ordering: .releasing)
    }

    func stop(writingTo path: String) -> Int {
        isOn.store(false, ordering: .releasing)
        usleep(100_000)
        let frames = count.load(ordering: .acquiring)
        let data = Data(bytes: samples, count: frames * 2 * MemoryLayout<Float>.size)
        try? data.write(to: URL(fileURLWithPath: path))
        return frames
    }

    /// Audio thread.
    func append(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count frames: Int) {
        guard isOn.load(ordering: .acquiring) else { return }
        let start = count.load(ordering: .relaxed)
        guard start + frames <= Self.capacity else { return }
        for index in 0..<frames {
            samples[(start + index) * 2] = left[index]
            samples[(start + index) * 2 + 1] = right[index]
        }
        count.store(start + frames, ordering: .releasing)
    }
}
#endif

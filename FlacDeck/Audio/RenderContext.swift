import Atomics
import AudioToolbox
import Foundation

/// Everything the audio thread touches. It copies samples from the ring buffer to the
/// output untouched; the exceptions are a short fade (8 ms) when playback is paused,
/// resumed or seeked, so those moments don't click, and the volume when it's below 100%.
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
    private let fadeStep: Float

    // Audio-thread-only state.
    private var gain: Float = 0
    private var step: Float = 0
    private var isHeld = true
    private var appliedVolume: Float = 1

    init(ring: PCMRingBuffer, sampleRate: Double) {
        self.ring = ring
        fadeStep = Float(1.0 / max(sampleRate * 0.008, 1))
    }

    deinit {
        underrunFrames.destroy()
        pendingRequest.destroy()
        heldFlag.destroy()
        volumeBits.destroy()
    }

    /// Any thread. 0 is silent, 1 plays the file as it is.
    func setVolume(_ volume: Float) {
        volumeBits.store(min(max(volume, 0), 1).bitPattern, ordering: .releasing)
    }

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
        case .fadeOut:
            if !isHeld {
                step = -fadeStep
            }
        case .unity:
            gain = 1
            step = 0
            setHeld(false)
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

        let got = ring.read(left: left, right: right, count: frameCount)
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

        // Volume: untouched at 100%. A change ramps across this buffer, so it doesn't click.
        let volume = Float(bitPattern: volumeBits.load(ordering: .acquiring))
        if volume != appliedVolume {
            let change = (volume - appliedVolume) / Float(max(frameCount, 1))
            var level = appliedVolume
            for index in 0..<frameCount {
                level += change
                left[index] *= level
                right[index] *= level
            }
            appliedVolume = volume
        } else if volume < 1 {
            for index in 0..<frameCount {
                left[index] *= volume
                right[index] *= volume
            }
        }
        return noErr
    }

    private func setHeld(_ value: Bool) {
        isHeld = value
        heldFlag.store(value, ordering: .releasing)
    }
}

import Atomics
import Foundation

/// Stereo float samples passed from the decoder thread (the only writer) to the
/// audio thread (the only reader) without locks.
///
/// Positions are frame counts since the last `reset`, they never wrap, so both
/// sides can talk about "frame N" of the stream.
nonisolated final class PCMRingBuffer: @unchecked Sendable {
    let capacity: Int
    private let left: UnsafeMutablePointer<Float>
    private let right: UnsafeMutablePointer<Float>
    /// The gain of each frame (ReplayGain), applied by the audio thread. 1 leaves it as it is.
    private let gain: UnsafeMutablePointer<Float>
    // Unmanaged atomics (no reference counting on the audio thread), freed in deinit.
    private let writePosition = UnsafeAtomic<Int64>.create(0)
    private let readPosition = UnsafeAtomic<Int64>.create(0)
    /// Set when no more frames are coming for now (song boundary or end of queue),
    /// so running dry is expected and not counted as a dropout.
    private let producerFinished = UnsafeAtomic<Bool>.create(false)

    init(capacity: Int) {
        self.capacity = max(capacity, 4096)
        left = .allocate(capacity: self.capacity)
        left.initialize(repeating: 0, count: self.capacity)
        right = .allocate(capacity: self.capacity)
        right.initialize(repeating: 0, count: self.capacity)
        gain = .allocate(capacity: self.capacity)
        gain.initialize(repeating: 1, count: self.capacity)
    }

    deinit {
        left.deallocate()
        right.deallocate()
        gain.deallocate()
        writePosition.destroy()
        readPosition.destroy()
        producerFinished.destroy()
    }

    var framesWritten: Int64 { writePosition.load(ordering: .acquiring) }
    var framesRead: Int64 { readPosition.load(ordering: .acquiring) }
    var availableToRead: Int { Int(framesWritten - framesRead) }
    var availableToWrite: Int { capacity - availableToRead }

    var isProducerFinished: Bool { producerFinished.load(ordering: .acquiring) }
    func setProducerFinished(_ finished: Bool) {
        producerFinished.store(finished, ordering: .releasing)
    }

    /// Writer side. Copies up to `count` frames and returns how many fit.
    func write(left sourceLeft: UnsafePointer<Float>, right sourceRight: UnsafePointer<Float>, gains sourceGain: UnsafePointer<Float>, count: Int) -> Int {
        let write = writePosition.load(ordering: .relaxed)
        let read = readPosition.load(ordering: .acquiring)
        let free = capacity - Int(write - read)
        let frames = min(count, free)
        guard frames > 0 else { return 0 }
        let start = Int(write % Int64(capacity))
        let firstPart = min(frames, capacity - start)
        (left + start).update(from: sourceLeft, count: firstPart)
        (right + start).update(from: sourceRight, count: firstPart)
        (gain + start).update(from: sourceGain, count: firstPart)
        if frames > firstPart {
            left.update(from: sourceLeft + firstPart, count: frames - firstPart)
            right.update(from: sourceRight + firstPart, count: frames - firstPart)
            gain.update(from: sourceGain + firstPart, count: frames - firstPart)
        }
        writePosition.store(write + Int64(frames), ordering: .releasing)
        return frames
    }

    /// Reader side (audio thread). Copies up to `count` frames and returns how many were there.
    func read(left destinationLeft: UnsafeMutablePointer<Float>, right destinationRight: UnsafeMutablePointer<Float>, gains destinationGain: UnsafeMutablePointer<Float>, count: Int) -> Int {
        let read = readPosition.load(ordering: .relaxed)
        let write = writePosition.load(ordering: .acquiring)
        let frames = min(count, Int(write - read))
        guard frames > 0 else { return 0 }
        let start = Int(read % Int64(capacity))
        let firstPart = min(frames, capacity - start)
        destinationLeft.update(from: left + start, count: firstPart)
        destinationRight.update(from: right + start, count: firstPart)
        destinationGain.update(from: gain + start, count: firstPart)
        if frames > firstPart {
            (destinationLeft + firstPart).update(from: left, count: frames - firstPart)
            (destinationRight + firstPart).update(from: right, count: frames - firstPart)
            (destinationGain + firstPart).update(from: gain, count: frames - firstPart)
        }
        readPosition.store(read + Int64(frames), ordering: .releasing)
        return frames
    }

    /// Writer side. Drops everything written after `position`, for example a next song
    /// that was decoded ahead but is no longer next. Only safe while the reader is well
    /// before `position`; the caller checks that.
    func truncate(to position: Int64) {
        let write = writePosition.load(ordering: .relaxed)
        guard position < write else { return }
        writePosition.store(position, ordering: .releasing)
    }

    /// Empties the buffer. Only call while the audio thread isn't reading (engine paused or stopped).
    func reset() {
        writePosition.store(0, ordering: .releasing)
        readPosition.store(0, ordering: .releasing)
        producerFinished.store(false, ordering: .releasing)
    }
}

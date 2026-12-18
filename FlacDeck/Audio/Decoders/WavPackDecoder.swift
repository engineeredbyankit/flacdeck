import Foundation
import wavpack

/// WavPack: lossless, hybrid (with its .wvc file when that's next to it) and float.
nonisolated final class WavPackDecoder: BlockDecoder {
    private static let block = 4_096
    private let context: OpaquePointer
    private let outputChannels: Int
    private let isFloat: Bool
    private let bits: Int
    private let scale: Float
    private let samples: UnsafeMutablePointer<Int32>
    private let fileChannels: Int

    override var codec: String { "WavPack" }
    override var bitDepth: Int { bits }
    override var nativeChannels: Int { fileChannels }

    init(url: URL) throws {
        var message = [CChar](repeating: 0, count: 81)
        let flags = OPEN_WVC | OPEN_2CH_MAX | OPEN_NORMALIZE | OPEN_DSD_AS_PCM
        guard let context = WavpackOpenFileInput(url.path(percentEncoded: false), &message, Int32(flags), 0) else {
            throw ExtraFormats.Failure.unreadable("This WavPack file can't be read: \(String(cString: message)).")
        }
        self.context = context
        outputChannels = Int(WavpackGetReducedChannels(context))
        fileChannels = Int(WavpackGetNumChannels(context))
        isFloat = WavpackGetMode(context) & MODE_FLOAT != 0
        bits = Int(WavpackGetBitsPerSample(context))
        scale = Float(1 / pow(2, Double(WavpackGetBytesPerSample(context) * 8 - 1)))
        let samples = UnsafeMutablePointer<Int32>.allocate(capacity: Self.block * max(outputChannels, 1))
        self.samples = samples
        do {
            try super.init(url: url, sampleRate: Double(WavpackGetSampleRate(context)), channels: outputChannels, lengthFrames: WavpackGetNumSamples64(context))
        } catch {
            WavpackCloseFile(context)
            samples.deallocate()
            throw error
        }
    }

    deinit {
        WavpackCloseFile(context)
        samples.deallocate()
    }

    override func decode() throws {
        let count = Int(WavpackUnpackSamples(context, samples, UInt32(Self.block)))
        guard count > 0 else { return }
        func value(_ index: Int) -> Float {
            isFloat ? Float(bitPattern: UInt32(bitPattern: samples[index])) : Float(samples[index]) * scale
        }
        for frame in 0..<count {
            left.append(value(frame * outputChannels))
            if outputChannels > 1 { right.append(value(frame * outputChannels + 1)) }
        }
    }

    override func jump(to frame: Int64) throws -> Int64 {
        guard WavpackSeekSample64(context, frame) != 0 else {
            throw ExtraFormats.Failure.unreadable("This WavPack file can't be played from the middle.")
        }
        return frame
    }
}

import AVFoundation
import Foundation

/// Turns an audio file into float samples. The player only talks to this protocol,
/// so other decoders (for example SFBAudioEngine for DSD, APE and WavPack) can be added later.
nonisolated protocol AudioDecoder: AnyObject {
    var url: URL { get }
    /// Float32, non-interleaved, at the file's own sample rate and channel count.
    var processingFormat: AVAudioFormat { get }
    var sampleRate: Double { get }
    var channelCount: Int { get }
    var lengthFrames: Int64 { get }
    var position: Int64 { get }
    func seek(to frame: Int64) throws
    /// Decodes up to `frames` frames into `buffer`. Returns 0 at the end of the file.
    func read(into buffer: AVAudioPCMBuffer, frames: AVAudioFrameCount) throws -> Int
}

nonisolated enum DecoderFactory {
    static func open(_ url: URL) throws -> AudioDecoder {
        try AppleAudioDecoder(url: url)
    }
}

/// Apple's own decoders through AVAudioFile: FLAC, ALAC, WAV, AIFF, MP3, AAC.
nonisolated final class AppleAudioDecoder: AudioDecoder {
    let url: URL
    let processingFormat: AVAudioFormat
    let sampleRate: Double
    let channelCount: Int
    let lengthFrames: Int64
    private let file: AVAudioFile

    init(url: URL) throws {
        self.url = url
        file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        processingFormat = file.processingFormat
        sampleRate = file.processingFormat.sampleRate
        channelCount = Int(file.processingFormat.channelCount)
        lengthFrames = file.length
    }

    var position: Int64 { file.framePosition }

    func seek(to frame: Int64) throws {
        file.framePosition = max(0, min(frame, lengthFrames))
    }

    func read(into buffer: AVAudioPCMBuffer, frames: AVAudioFrameCount) throws -> Int {
        if file.framePosition >= lengthFrames {
            return 0
        }
        buffer.frameLength = 0
        try file.read(into: buffer, frameCount: min(frames, buffer.frameCapacity))
        return Int(buffer.frameLength)
    }
}

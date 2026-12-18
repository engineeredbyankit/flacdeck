import AVFoundation
import Foundation

/// Turns an audio file into float samples. The player only talks to this protocol: behind it
/// are Apple's decoders, and FlacDeck's own in Decoders/ for what those don't play.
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
        if ExtraFormats.contains(url), let decoder = try ExtraFormats.open(url) {
            return decoder
        }
        return try AppleAudioDecoder(url: url)
    }

    /// The song's file, or only its part of it when it's a song of a CUE sheet.
    static func open(_ item: PlaybackItem) throws -> AudioDecoder {
        let decoder = try open(item.url)
        guard let cue = item.cue else { return decoder }
        return try PartDecoder(decoder, from: cue.start, to: cue.end)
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

/// A part of a file as if it were a file of its own: a song of a CUE sheet. A song ends on the
/// very sample the next one starts on, so they play without a gap, as on the CD.
nonisolated final class PartDecoder: AudioDecoder {
    private let whole: AudioDecoder
    private let first: Int64
    let lengthFrames: Int64

    enum PartError: LocalizedError {
        case outsideFile
        var errorDescription: String? { "The CUE sheet says this song starts after the file ends." }
    }

    init(_ whole: AudioDecoder, from start: Double, to end: Double?) throws {
        self.whole = whole
        first = Int64((start * whole.sampleRate).rounded())
        let last = end.map { Int64(($0 * whole.sampleRate).rounded()) } ?? whole.lengthFrames
        lengthFrames = min(last, whole.lengthFrames) - first
        guard lengthFrames > 0 else { throw PartError.outsideFile }
        if first > 0 {
            try whole.seek(to: first)
        }
    }

    var url: URL { whole.url }
    var processingFormat: AVAudioFormat { whole.processingFormat }
    var sampleRate: Double { whole.sampleRate }
    var channelCount: Int { whole.channelCount }
    var position: Int64 { whole.position - first }

    func seek(to frame: Int64) throws {
        try whole.seek(to: first + max(0, min(frame, lengthFrames)))
    }

    func read(into buffer: AVAudioPCMBuffer, frames: AVAudioFrameCount) throws -> Int {
        let left = lengthFrames - position
        guard left > 0 else { return 0 }
        return try whole.read(into: buffer, frames: AVAudioFrameCount(min(Int64(frames), left)))
    }
}

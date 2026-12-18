import AVFoundation
import Foundation

/// The formats Apple's decoders don't play on every macOS FlacDeck supports.
nonisolated enum ExtraFormats {
    static let extensions: Set<String> = ["opus", "ogg", "oga", "ape", "wv", "dsf", "dff"]

    static func contains(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    enum Failure: LocalizedError {
        case unreadable(String)
        var errorDescription: String? {
            switch self {
            case .unreadable(let why): why
            }
        }
    }

    /// Nil when Apple's decoder should try: an .ogg file with FLAC in it.
    static func open(_ url: URL) throws -> BlockDecoder? {
        switch url.pathExtension.lowercased() {
        case "opus", "ogg", "oga":
            switch try OggPackets.kind(of: url) {
            case .opus: return try OpusDecoder(url: url)
            case .vorbis: return try VorbisDecoder(url: url)
            case .other: return nil
            }
        case "ape": return try MonkeysAudioDecoder(url: url)
        case "wv": return try WavPackDecoder(url: url)
        case "dsf", "dff": return try DSDDecoder(url: url)
        default: return nil
        }
    }
}

/// The shared part of the decoders that hand out samples in blocks of their own size: keeps
/// what's left of a block for the next read, and the exact position.
///
/// Files with more than two channels play their front left and right, like everywhere else in
/// FlacDeck.
nonisolated class BlockDecoder: AudioDecoder {
    let url: URL
    let processingFormat: AVAudioFormat
    let sampleRate: Double
    let channelCount: Int
    let lengthFrames: Int64
    private(set) var position: Int64 = 0

    /// Filled by `decode`, one array per channel (the second stays empty for mono).
    final var left: [Float] = []
    final var right: [Float] = []
    private var used = 0
    private var isAtEnd = false

    /// What the song's own format says, for the library.
    var codec: String { "" }
    /// 0 when the format has no fixed bit depth.
    var bitDepth: Int { 0 }
    /// The song's own rate and channels, where that isn't what comes out.
    var nativeSampleRate: Int { Int(sampleRate) }
    var nativeChannels: Int { channelCount }

    init(url: URL, sampleRate: Double, channels: Int, lengthFrames: Int64) throws {
        self.url = url
        self.sampleRate = sampleRate
        channelCount = min(channels, 2)
        self.lengthFrames = lengthFrames
        guard channels > 0, lengthFrames > 0, (8_000...768_000).contains(sampleRate),
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: AVAudioChannelCount(min(channels, 2)), interleaved: false) else {
            throw ExtraFormats.Failure.unreadable("The file has no music in it, or is damaged.")
        }
        processingFormat = format
    }

    /// Puts the next samples in `left` and `right`. Leaves them empty at the end.
    func decode() throws {}

    /// Goes to `frame` or a bit before it, and returns where the next block starts.
    func jump(to frame: Int64) throws -> Int64 { 0 }

    final func seek(to frame: Int64) throws {
        let target = max(0, min(frame, lengthFrames))
        position = target
        left.removeAll(keepingCapacity: true)
        right.removeAll(keepingCapacity: true)
        used = 0
        isAtEnd = target >= lengthFrames
        guard !isAtEnd else { return }
        var start = try jump(to: target)
        while start < target {
            try nextBlock()
            guard !left.isEmpty else {
                isAtEnd = true
                return
            }
            used = Int(min(target - start, Int64(left.count)))
            start += Int64(used)
        }
    }

    private func nextBlock() throws {
        left.removeAll(keepingCapacity: true)
        right.removeAll(keepingCapacity: true)
        used = 0
        try decode()
    }

    final func read(into buffer: AVAudioPCMBuffer, frames: AVAudioFrameCount) throws -> Int {
        guard let data = buffer.floatChannelData else { return 0 }
        let wanted = Int(min(Int64(min(frames, buffer.frameCapacity)), lengthFrames - position))
        var done = 0
        while done < wanted, !isAtEnd {
            if used >= left.count {
                try nextBlock()
                if left.isEmpty {
                    isAtEnd = true
                    break
                }
            }
            let count = min(wanted - done, left.count - used)
            left.withUnsafeBufferPointer { (data[0] + done).update(from: $0.baseAddress! + used, count: count) }
            if channelCount > 1 {
                right.withUnsafeBufferPointer { (data[1] + done).update(from: $0.baseAddress! + used, count: count) }
            }
            used += count
            done += count
        }
        position += Int64(done)
        buffer.frameLength = AVAudioFrameCount(done)
        return done
    }
}

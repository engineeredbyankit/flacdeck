import Copus
import Foundation

/// Opus through libopus. It always decodes at 48 kHz, whatever the original's rate was.
nonisolated final class OpusDecoder: BlockDecoder {
    private static let rate = 48_000
    /// The longest an Opus packet can be: 120 ms.
    private static let longest = 5_760
    /// Decoded before the spot after a seek, so the decoder has settled. At least 80 ms (RFC
    /// 7845); half a second is closer to what plays without a seek, and still takes no time.
    private static let preroll: Int64 = 24_000

    private let ogg: OggPackets
    private let decoder: OpaquePointer
    private let streamChannels: Int
    /// The file's channels that are front left and right.
    private let sides: (left: Int, right: Int)
    private let gain: Float
    private let dataStart: UInt64
    /// The stream's position at its first sample, and where the song starts in it.
    private let first: Int64
    private let songStart: Int64
    private let songEnd: Int64
    /// The stream's position at the next packet.
    private var granule: Int64
    /// Still to skip after a jump.
    private var skipUntil: Int64
    private let pcm: UnsafeMutablePointer<Float>

    override var codec: String { "Opus" }
    override var nativeChannels: Int { streamChannels }

    init(url: URL) throws {
        let damaged = ExtraFormats.Failure.unreadable("This Opus file is damaged.")
        ogg = try OggPackets(url: url)
        guard let head = try ogg.packet(), head.count >= 19, head.starts(with: Array("OpusHead".utf8)), head[8] < 16, head[9] > 0 else { throw damaged }
        streamChannels = Int(head[9])
        let preskip = Int64(head[10]) | Int64(head[11]) << 8
        let decibels = Double(Int16(bitPattern: UInt16(head[16]) | UInt16(head[17]) << 8)) / 256
        gain = decibels == 0 ? 1 : Float(pow(10, decibels / 20))
        var streams = 1
        var coupled = streamChannels - 1
        var mapping: [UInt8] = [0, 1]
        if head[18] != 0 {
            guard head.count >= 21 + streamChannels else { throw damaged }
            streams = Int(head[19])
            coupled = Int(head[20])
            mapping = Array(head[21..<(21 + streamChannels)])
        } else if streamChannels > 2 {
            throw damaged
        }
        // Three channels and five or more: left, center, right, …
        sides = streamChannels == 3 || streamChannels > 4 ? (0, 2) : (0, min(1, streamChannels - 1))
        guard try ogg.packet() != nil else { throw damaged }     // the tags
        dataStart = ogg.offset
        // A recording of a live stream doesn't start at 0: its first page tells where it does.
        guard let page = try ogg.page(from: dataStart, before: ogg.length), let last = try ogg.lastGranule() else { throw damaged }
        var start: Int64 = 0
        if page.granule >= 0, page.granule != last {
            ogg.restart(at: page.offset)
            var length: Int64 = 0
            while !ogg.isBetweenPages || length == 0 {
                guard ogg.offset <= page.end, let packet = try ogg.packet(), ogg.offset <= page.end else { break }
                length += Int64(Self.samples(in: packet))
                if ogg.isBetweenPages { break }
            }
            start = max(page.granule - length, 0)
        }
        ogg.restart(at: dataStart)
        first = start
        songStart = start + preskip
        songEnd = last
        granule = start
        skipUntil = songStart
        var failure: Int32 = 0
        guard let decoder = opus_multistream_decoder_create(Int32(Self.rate), Int32(streamChannels), Int32(streams), Int32(coupled), mapping, &failure) else { throw damaged }
        self.decoder = decoder
        let pcm = UnsafeMutablePointer<Float>.allocate(capacity: Self.longest * streamChannels)
        self.pcm = pcm
        do {
            try super.init(url: url, sampleRate: Double(Self.rate), channels: streamChannels, lengthFrames: last - start - preskip)
        } catch {
            // deinit doesn't run for an object that was never finished.
            opus_multistream_decoder_destroy(decoder)
            pcm.deallocate()
            throw error
        }
    }

    deinit {
        opus_multistream_decoder_destroy(decoder)
        pcm.deallocate()
    }

    private static func samples(in packet: [UInt8]) -> Int {
        max(Int(opus_packet_get_nb_samples(packet, Int32(packet.count), Int32(rate))), 0)
    }

    override func decode() throws {
        while let packet = try ogg.packet() {
            var count = Int(opus_multistream_decode_float(decoder, packet, Int32(packet.count), pcm, Int32(Self.longest), 0))
            if count < 0 {
                // A damaged packet is a short silence, not the end of the song.
                count = min(Self.samples(in: packet), Self.longest)
                pcm.update(repeating: 0, count: count * streamChannels)
            }
            let start = granule
            granule += Int64(count)
            let from = Int(max(skipUntil - start, 0))
            guard from < count else { continue }
            left.reserveCapacity(count)
            right.reserveCapacity(count)
            for index in from..<count {
                left.append(pcm[index * streamChannels + sides.left] * gain)
                if streamChannels > 1 { right.append(pcm[index * streamChannels + sides.right] * gain) }
            }
            return
        }
    }

    override func jump(to frame: Int64) throws -> Int64 {
        let target = songStart + frame
        let goal = target - Self.preroll
        _ = opus_multistream_decoder_reset(decoder)
        skipUntil = target
        // The last page that ends before the goal, found by halving the file.
        var low = dataStart
        var high = ogg.length
        var best: OggPackets.Page?
        while low < high {
            let middle = low + (high - low) / 2
            var page = try ogg.page(from: middle, before: high)
            while let found = page, found.granule < 0 {
                page = try ogg.page(from: found.end, before: high)
            }
            if let page, page.granule <= goal {
                best = page
                low = page.end
            } else {
                high = middle
            }
        }
        if let best {
            ogg.resume(after: best)
            granule = best.granule
        } else {
            ogg.restart(at: dataStart)
            granule = first
        }
        return frame
    }
}

/// libopus keeps the decoder's reset behind a C function with a variable number of arguments,
/// which Swift can't call. (In FlacDeck-Bridging-Header.h.)
nonisolated private func opus_multistream_decoder_reset(_ decoder: OpaquePointer) -> Int32 {
    FLDOpusReset(UnsafeMutableRawPointer(decoder))
}

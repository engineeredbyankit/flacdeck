import Foundation
import vorbis

/// Ogg Vorbis through libvorbisfile.
nonisolated final class VorbisDecoder: BlockDecoder {
    private let file: UnsafeMutablePointer<OggVorbis_File>
    private let streamChannels: Int
    private let sides: (left: Int, right: Int)

    override var codec: String { "Vorbis" }
    override var nativeChannels: Int { streamChannels }

    init(url: URL) throws {
        let damaged = ExtraFormats.Failure.unreadable("This Ogg Vorbis file is damaged.")
        let file = UnsafeMutablePointer<OggVorbis_File>.allocate(capacity: 1)
        self.file = file
        guard ov_fopen(url.path(percentEncoded: false), file) == 0 else {
            file.deallocate()
            throw damaged
        }
        guard let info = ov_info(file, 0)?.pointee, info.channels > 0 else {
            ov_clear(file)
            file.deallocate()
            throw damaged
        }
        streamChannels = Int(info.channels)
        sides = streamChannels == 3 || streamChannels > 4 ? (0, 2) : (0, min(1, streamChannels - 1))
        // Several recordings one after another in a file play as one, as long as they match.
        let links = Int(ov_streams(file))
        let match = (0..<links).allSatisfy { link in
            guard let other = ov_info(file, Int32(link))?.pointee else { return false }
            return other.rate == info.rate && other.channels == info.channels
        }
        do {
            try super.init(url: url, sampleRate: Double(info.rate), channels: streamChannels, lengthFrames: ov_pcm_total(file, match ? -1 : 0))
        } catch {
            ov_clear(file)
            file.deallocate()
            throw error
        }
    }

    deinit {
        ov_clear(file)
        file.deallocate()
    }

    override func decode() throws {
        var stream: Int32 = 0
        var pcm: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>?
        for _ in 0..<1_000 {
            let count = ov_read_float(file, &pcm, 4_096, &stream)
            if count == Int(OV_HOLE) { continue }       // damaged spot: goes on after it
            guard count > 0, let pcm, let l = pcm[sides.left] else { return }
            left.append(contentsOf: UnsafeBufferPointer(start: l, count: Int(count)))
            if streamChannels > 1, let r = pcm[sides.right] {
                right.append(contentsOf: UnsafeBufferPointer(start: r, count: Int(count)))
            }
            return
        }
    }

    override func jump(to frame: Int64) throws -> Int64 {
        guard ov_pcm_seek(file, frame) == 0 else {
            throw ExtraFormats.Failure.unreadable("This Ogg Vorbis file can't be played from the middle.")
        }
        return frame
    }
}

import Foundation

/// Monkey's Audio (.ape), every version and level.
nonisolated final class MonkeysAudioDecoder: BlockDecoder {
    private static let block = 4_096
    private let ape: OpaquePointer
    private let info: FLDApeInfo
    private let buffer: UnsafeMutableRawPointer

    override var codec: String { "APE" }
    override var bitDepth: Int { Int(info.bitsPerSample) }
    override var nativeChannels: Int { Int(info.channels) }

    init(url: URL) throws {
        var info = FLDApeInfo()
        guard let ape = FLDApeOpen(url.path(percentEncoded: false), &info) else {
            throw ExtraFormats.Failure.unreadable("This Monkey's Audio file is damaged.")
        }
        self.ape = ape
        self.info = info
        guard (1...4).contains(info.bytesPerSample), (1...32).contains(info.channels) else {
            FLDApeClose(ape)
            throw ExtraFormats.Failure.unreadable("This Monkey's Audio file is damaged.")
        }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Self.block * Int(info.channels * info.bytesPerSample), alignment: 16)
        self.buffer = buffer
        do {
            try super.init(url: url, sampleRate: Double(info.sampleRate), channels: Int(info.channels), lengthFrames: info.frames)
        } catch {
            FLDApeClose(ape)
            buffer.deallocate()
            throw error
        }
    }

    deinit {
        FLDApeClose(ape)
        buffer.deallocate()
    }

    override func decode() throws {
        let count = Int(FLDApeRead(ape, buffer, Int64(Self.block)))
        guard count >= 0 else { throw ExtraFormats.Failure.unreadable("This Monkey's Audio file is damaged.") }
        let channels = Int(info.channels)
        let bytes = buffer.assumingMemoryBound(to: UInt8.self)
        let size = Int(info.bytesPerSample)
        let isFloat = info.isFloat
        func value(_ index: Int) -> Float {
            let at = bytes + index * size
            switch size {
            case 1: return (Float(at[0]) - 128) / 128       // 8-bit WAV counts from 0
            case 2: return Float(Int16(truncatingIfNeeded: Int(at[0]) | Int(at[1]) << 8)) / 32_768
            case 3: return Float(Int32(truncatingIfNeeded: (Int(at[0]) << 8 | Int(at[1]) << 16 | Int(at[2]) << 24)) >> 8) / 8_388_608
            default:
                let raw = UInt32(at[0]) | UInt32(at[1]) << 8 | UInt32(at[2]) << 16 | UInt32(at[3]) << 24
                return isFloat ? Float(bitPattern: raw) : Float(Int32(bitPattern: raw)) / 2_147_483_648
            }
        }
        for frame in 0..<count {
            left.append(value(frame * channels))
            if channels > 1 { right.append(value(frame * channels + 1)) }
        }
    }

    override func jump(to frame: Int64) throws -> Int64 {
        guard FLDApeSeek(ape, frame) else {
            throw ExtraFormats.Failure.unreadable("This Monkey's Audio file can't be played from the middle.")
        }
        return frame
    }
}

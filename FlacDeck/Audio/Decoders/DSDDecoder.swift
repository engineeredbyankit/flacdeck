import Foundation

/// Where the sound is in a DSF or DFF file: the two kinds of file SACD music (DSD) comes in.
nonisolated struct DSDFile {
    var sampleRate = 0
    var channels = 0
    /// One-bit samples in each channel.
    var samples: Int64 = 0
    var dataStart: UInt64 = 0
    /// DSF keeps 4096 bytes of one channel, then of the next. DFF has a byte of each in turn.
    var blockSize = 1
    /// DSF's first sample is the lowest bit of a byte, DFF's the highest.
    var lowestBitFirst = false
    /// The ID3 tag, when there is one.
    var tag: Range<UInt64>?

    static func read(_ handle: FileHandle) throws -> DSDFile {
        let length = try handle.seekToEnd()
        func bytes(_ offset: UInt64, _ count: Int) throws -> [UInt8]? {
            guard offset <= length, UInt64(count) <= length - offset else { return nil }
            try handle.seek(toOffset: offset)
            return try handle.read(upToCount: count).map { [UInt8]($0) }
        }
        func little(_ b: [UInt8], _ at: Int, _ count: Int) -> UInt64 { (0..<count).reduce(0) { $0 | UInt64(b[at + $1]) << (8 * UInt64($1)) } }
        func big(_ b: [UInt8], _ at: Int, _ count: Int) -> UInt64 { (0..<count).reduce(0) { $0 << 8 | UInt64(b[at + $1]) } }
        func name(_ b: [UInt8], _ at: Int = 0) -> String { String(decoding: b[at..<(at + 4)], as: UTF8.self) }
        let damaged = ExtraFormats.Failure.unreadable("This DSD file is damaged.")
        var file = DSDFile()
        guard let head = try bytes(0, 28) else { throw damaged }

        if name(head) == "DSD " {
            guard let format = try bytes(28, 64), name(format) == "fmt ", name(format, 52) == "data" else { throw damaged }
            file.channels = Int(little(format, 24, 4))
            file.sampleRate = Int(little(format, 28, 4))
            file.lowestBitFirst = little(format, 32, 4) == 1
            file.samples = Int64(clamping: little(format, 36, 8))
            file.blockSize = Int(little(format, 44, 4))
            file.dataStart = 92
            let tag = little(head, 20, 8)
            if tag > 0, tag < length { file.tag = tag..<length }
            guard file.channels > 0, file.blockSize > 0, file.blockSize <= 1 << 20 else { throw damaged }
            // A file that was cut off is shorter than it says.
            let stored = (length - file.dataStart) / UInt64(file.blockSize * file.channels) * UInt64(file.blockSize) * 8
            file.samples = min(file.samples, Int64(clamping: stored))
            return file
        }

        guard name(head) == "FRM8", name(head, 12) == "DSD " else { throw damaged }
        var offset: UInt64 = 16
        while let chunk = try bytes(offset, 12) {
            let size = big(chunk, 4, 8)
            let body = offset + 12
            // The sound of a file that was cut off is shorter than it says. Nothing comes after it.
            guard size <= length || name(chunk) == "DSD " else { break }
            switch name(chunk) {
            case "PROP":
                var inner = body + 4
                while inner + 12 <= body + size, let part = try bytes(inner, 12) {
                    let partSize = big(part, 4, 8)
                    guard partSize <= size, let value = try bytes(inner + 12, Int(min(partSize, 4))) else { break }
                    switch name(part) {
                    case "FS  " where value.count == 4: file.sampleRate = Int(big(value, 0, 4))
                    case "CHNL" where value.count >= 2: file.channels = Int(big(value, 0, 2))
                    case "CMPR" where value.count == 4 && name(value) != "DSD ":
                        throw ExtraFormats.Failure.unreadable("This DFF file is compressed with DST, which FlacDeck can't play.")
                    default: break
                    }
                    inner += 12 + partSize + partSize % 2
                }
            case "DSD ":
                file.dataStart = body
                let stored = min(size, length - body)
                guard file.channels > 0 else { throw damaged }
                file.samples = Int64(stored / UInt64(file.channels)) * 8
            case "ID3 ":
                file.tag = body..<min(body + size, length)
            default:
                break
            }
            guard size <= length else { break }
            offset = body + size + size % 2
        }
        guard file.samples > 0 else { throw damaged }
        return file
    }
}

/// DSD, the one-bit format of SACDs, turned into PCM at 88.2 kHz (96 for the rare 48 kHz
/// kind): a low-pass filter takes the music out of the one-bit stream and leaves out the
/// noise above hearing that the format puts there.
nonisolated final class DSDDecoder: BlockDecoder {
    private static let block = 2_048
    private let handle: FileHandle
    private let file: DSDFile
    /// Bytes of one channel for each output sample.
    private let step: Int
    /// Bytes the filter reaches over.
    private let reach: Int
    /// For each byte of the filter's reach and each of its 256 values, what it adds up to.
    private let table: UnsafeMutablePointer<Float>
    private var frame: Int64 = 0

    override var codec: String { "DSD\(Int((Double(file.sampleRate) / 44_100).rounded()))" }
    override var nativeSampleRate: Int { file.sampleRate }
    override var nativeChannels: Int { file.channels }

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        file = try DSDFile.read(handle)
        let rate = file.sampleRate % 48_000 == 0 ? 96_000 : 88_200
        guard file.sampleRate % rate == 0, file.sampleRate / rate % 8 == 0, (1_000_000...50_000_000).contains(file.sampleRate) else {
            throw ExtraFormats.Failure.unreadable("This DSD file has a sample rate FlacDeck can't play.")
        }
        step = file.sampleRate / rate / 8
        // Flat up to 21 kHz, and down 130 dB from 39 kHz.
        reach = 168 * (file.sampleRate / rate) / 32
        let table = Self.makeTable(taps: reach * 8, cutoff: 30_000 / Double(file.sampleRate), lowestBitFirst: file.lowestBitFirst)
        self.table = table
        do {
            try super.init(url: url, sampleRate: Double(rate), channels: file.channels, lengthFrames: file.samples / 8 / Int64(step))
        } catch {
            table.deallocate()
            throw error
        }
    }

    deinit {
        table.deallocate()
        try? handle.close()
    }

    private static func makeTable(taps: Int, cutoff: Double, lowestBitFirst: Bool) -> UnsafeMutablePointer<Float> {
        func bessel(_ x: Double) -> Double {
            var sum = 1.0
            var term = 1.0
            for k in 1...60 {
                term *= (x / 2 / Double(k)) * (x / 2 / Double(k))
                sum += term
            }
            return sum
        }
        let beta = 0.1102 * (130 - 8.7)
        let middle = Double(taps - 1) / 2
        var filter = (0..<taps).map { index -> Double in
            let x = Double(index) - middle
            let sinc = x == 0 ? 2 * cutoff : sin(2 * .pi * cutoff * x) / (.pi * x)
            return sinc * bessel(beta * (1 - (x / middle) * (x / middle)).squareRoot()) / bessel(beta)
        }
        let sum = filter.reduce(0, +)
        filter = filter.map { $0 / sum }
        let table = UnsafeMutablePointer<Float>.allocate(capacity: taps / 8 * 256)
        for byte in 0..<(taps / 8) {
            for value in 0..<256 {
                var total = 0.0
                for bit in 0..<8 {
                    let isSet = value >> (lowestBitFirst ? bit : 7 - bit) & 1 == 1
                    total += isSet ? filter[byte * 8 + bit] : -filter[byte * 8 + bit]
                }
                table[byte * 256 + value] = Float(total)
            }
        }
        return table
    }

    override func jump(to frame: Int64) throws -> Int64 {
        self.frame = frame
        return frame
    }

    override func decode() throws {
        let count = Int(min(Int64(Self.block), lengthFrames - frame))
        guard count > 0 else { return }
        // One channel's bytes from `start` on. Before the song and after it there are none.
        let start = frame * Int64(step) - Int64(reach / 2)
        let needed = count * step + reach
        let channels = try bytes(from: start, count: needed)
        for (index, channel) in channels.enumerated() {
            var output = [Float](repeating: 0, count: count)
            let total = file.samples / 8
            channel.withUnsafeBufferPointer { source in
                for n in 0..<count {
                    let at = n * step
                    let from = max(0, Int(clamping: -(start + Int64(at))))
                    let to = min(reach, Int(clamping: total - start - Int64(at)))
                    var sum = 0.0
                    var k = from
                    while k < to {
                        sum += Double(table[k << 8 + Int(source[at + k])])
                        k += 1
                    }
                    output[n] = Float(sum)
                }
            }
            if index == 0 { left = output } else { right = output }
        }
        frame += Int64(count)
    }

    /// `count` bytes of the first two channels, from byte `start` of each.
    private func bytes(from start: Int64, count: Int) throws -> [[UInt8]] {
        let played = min(file.channels, 2)
        var result = [[UInt8]](repeating: [UInt8](repeating: 0, count: count), count: played)
        let size = Int64(file.blockSize)
        let all = Int64(file.channels)
        let first = max(start, 0)
        let last = min(start + Int64(count), file.samples / 8)
        guard first < last else { return result }
        let firstBlock = first / size
        let blocks = (last - 1) / size - firstBlock + 1
        try handle.seek(toOffset: file.dataStart + UInt64(firstBlock * size * all))
        guard let data = try handle.read(upToCount: Int(blocks * size * all)) else { return result }
        data.withUnsafeBytes { raw in
            for byte in first..<last {
                let block = byte / size - firstBlock
                for channel in 0..<played {
                    let at = Int((block * all + Int64(channel)) * size + byte % size)
                    if at < raw.count { result[channel][Int(byte - start)] = raw[at] }
                }
            }
        }
        return result
    }
}

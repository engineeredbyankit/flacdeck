import Foundation

/// Tags that taggers add under their own names, like REPLAYGAIN_TRACK_GAIN, which Apple's
/// tag reader doesn't give (or gives without the name). Read straight from the file, only the
/// parts that hold tags, so it's quick enough to do right before a song plays.
///
/// - FLAC: every Vorbis comment, the usual ones too.
/// - MP3 (and AAC files with an ID3 tag): ID3v2 TXXX frames, and an APE tag at the end.
/// - M4A: the "----" items that iTunes-style taggers write.
/// - WAV and AIFF: the TXXX frames of an ID3 chunk.
nonisolated enum CustomTags {
    typealias Tag = (key: String, value: String)

    static func read(from url: URL) -> [Tag] {
        switch url.pathExtension.lowercased() {
        case "flac":
            return (try? FLACMetadata.read(from: url, includePictures: false).comments) ?? []
        case let kind where ExtraFormats.extensions.contains(kind):
            return ExtraTags.read(from: url, includePictures: false)?.comments ?? []
        case "m4a", "alac", "mp4":
            return (try? mp4(url)) ?? []
        case "wav", "aif", "aiff", "aifc":
            return (try? chunked(url)) ?? []
        default:
            let id3 = (try? id3AtStart(url)) ?? []
            return id3 + ((try? APETag.read(from: url)) ?? [])
        }
    }

    // MARK: ID3v2

    private static func id3AtStart(_ url: URL) throws -> [Tag] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let header = try handle.read(upToCount: 10), header.count == 10 else { return [] }
        let bytes = [UInt8](header)
        guard bytes.starts(with: Array("ID3".utf8)) else { return [] }
        let size = synchsafe(bytes, 6)
        guard size > 0, size < 64_000_000, let body = try handle.read(upToCount: size) else { return [] }
        return id3Frames(bytes + [UInt8](body))
    }

    /// The TXXX frames ("user defined text") of a whole ID3v2 tag, header included.
    static func id3Frames(_ tag: [UInt8]) -> [Tag] {
        id3RawFrames(tag).compactMap { $0.name == "TXXX" || $0.name == "TXX" ? userText($0.content) : nil }
    }

    /// Every frame of a whole ID3v2 tag that can be read, by its name.
    static func id3RawFrames(_ tag: [UInt8]) -> [(name: String, content: [UInt8])] {
        guard tag.count > 10, tag.starts(with: Array("ID3".utf8)) else { return [] }
        let version = tag[3]
        let flags = tag[5]
        let end = min(10 + synchsafe(tag, 6), tag.count)
        var body = Array(tag[10..<end])
        if flags & 0x80 != 0, version < 4 {
            body = removingUnsynchronisation(body)
        }
        var index = 0
        if flags & 0x40 != 0, version >= 3, body.count >= 4 {
            // The extended header. Version 4 counts its own size field, version 3 doesn't.
            index = version >= 4 ? synchsafe(body, 0) : bigEndian(body, 0, 4) + 4
        }
        let headerSize = version == 2 ? 6 : 10
        var frames: [(name: String, content: [UInt8])] = []
        while index >= 0, index + headerSize <= body.count, body[index] != 0 {
            let name = String(decoding: body[index..<(index + (version == 2 ? 3 : 4))], as: UTF8.self)
            let size = version == 2 ? bigEndian(body, index + 3, 3)
                : (version >= 4 ? synchsafe(body, index + 4) : bigEndian(body, index + 4, 4))
            let start = index + headerSize
            guard size > 0, start + size <= body.count else { break }
            var content = Array(body[start..<(start + size)])
            var readable = true
            if version >= 4 {
                let format = body[index + 9]
                readable = format & 0x0C == 0      // not compressed or encrypted
                if format & 0x01 != 0, content.count >= 4 { content.removeFirst(4) }
                if format & 0x02 != 0 { content = removingUnsynchronisation(content) }
            } else if version == 3 {
                readable = body[index + 9] & 0xC0 == 0
            }
            if readable {
                frames.append((name, content))
            }
            index = start + size
        }
        return frames
    }

    /// The text of a TXXX frame: the encoding, the name, a zero, the value.
    private static func userText(_ bytes: [UInt8]) -> Tag? {
        guard let encoding = bytes.first, let (name, rest) = split(Array(bytes.dropFirst()), encoding) else { return nil }
        let key = decode(name, encoding)
        let value = decode(rest, encoding)
        return key.isEmpty || value.isEmpty ? nil : (key, value)
    }

    /// The text before the first zero, and what comes after it.
    static func split(_ text: [UInt8], _ encoding: UInt8) -> (ArraySlice<UInt8>, ArraySlice<UInt8>)? {
        let wide = encoding == 1 || encoding == 2
        var split: Int?
        var index = 0
        while index + (wide ? 1 : 0) < text.count {
            if text[index] == 0, !wide || text[index + 1] == 0 {
                split = index
                break
            }
            index += wide ? 2 : 1
        }
        guard let split else { return nil }
        return (text[..<split], text[min(split + (wide ? 2 : 1), text.count)...])
    }

    static func decode(_ part: ArraySlice<UInt8>, _ encoding: UInt8) -> String {
        let data = Data(part)
        let string: String?
        switch encoding {
        case 0: string = String(data: data, encoding: .isoLatin1)
        case 1: string = data.isEmpty ? "" : String(data: data, encoding: .utf16)
        case 2: string = String(data: data, encoding: .utf16BigEndian)
        default: string = String(decoding: data, as: UTF8.self)
        }
        return (string ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
    }

    private static func removingUnsynchronisation(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            result.append(bytes[index])
            if bytes[index] == 0xFF, index + 1 < bytes.count, bytes[index + 1] == 0 {
                index += 1
            }
            index += 1
        }
        return result
    }

    // MARK: WAV and AIFF

    /// Walks the chunks of a WAV (RIFF) or AIFF (FORM) file to its ID3 chunk.
    private static func chunked(_ url: URL) throws -> [Tag] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let header = try handle.read(upToCount: 12), header.count == 12 else { return [] }
        let kind = String(decoding: header.prefix(4), as: UTF8.self)
        guard kind == "RIFF" || kind == "FORM" else { return [] }
        let big = kind == "FORM"
        var offset: UInt64 = 12
        for _ in 0..<1_000 {
            try handle.seek(toOffset: offset)
            guard let chunk = try handle.read(upToCount: 8), chunk.count == 8 else { return [] }
            let bytes = [UInt8](chunk)
            let name = String(decoding: bytes[0..<4], as: UTF8.self).uppercased()
            let size = big ? bigEndian(bytes, 4, 4) : Int(bytes[4]) | Int(bytes[5]) << 8 | Int(bytes[6]) << 16 | Int(bytes[7]) << 24
            if name == "ID3 " {
                guard size < 64_000_000, let data = try handle.read(upToCount: size) else { return [] }
                return id3Frames([UInt8](data))
            }
            offset += 8 + UInt64(size) + UInt64(size & 1)
        }
        return []
    }

    // MARK: M4A

    private static func mp4(_ url: URL) throws -> [Tag] {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        // Down to the tags: moov → udta → meta → ilst. meta has 4 bytes before its first atom.
        var range: Range<UInt64> = 0..<length
        for (name, skip) in [("moov", 0), ("udta", 0), ("meta", 4), ("ilst", 0)] as [(String, UInt64)] {
            guard let atom = try atoms(in: range, handle).first(where: { $0.name == name }) else { return [] }
            range = min(atom.body.lowerBound + skip, atom.body.upperBound)..<atom.body.upperBound
        }
        var tags: [Tag] = []
        for item in try atoms(in: range, handle) where item.name == "----" {
            var key = ""
            var value = ""
            for part in try atoms(in: item.body, handle) where part.body.count < 1_000_000 {
                try handle.seek(toOffset: part.body.lowerBound)
                guard let data = try handle.read(upToCount: Int(part.body.count)) else { continue }
                if part.name == "name" {
                    key = String(decoding: data.dropFirst(4), as: UTF8.self)
                } else if part.name == "data" {
                    value = String(decoding: data.dropFirst(8), as: UTF8.self)
                }
            }
            if !key.isEmpty, !value.isEmpty {
                tags.append((key, value.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }
        return tags
    }

    private static func atoms(in range: Range<UInt64>, _ handle: FileHandle) throws -> [(name: String, body: Range<UInt64>)] {
        var found: [(name: String, body: Range<UInt64>)] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound, found.count < 10_000 {
            try handle.seek(toOffset: offset)
            guard let data = try handle.read(upToCount: 16), data.count >= 8 else { break }
            let bytes = [UInt8](data)
            var size = UInt64(bigEndian(bytes, 0, 4))
            var header: UInt64 = 8
            if size == 1, bytes.count == 16 {
                size = UInt64(bigEndian(bytes, 8, 4)) << 32 | UInt64(bigEndian(bytes, 12, 4))
                header = 16
            } else if size == 0 {
                size = range.upperBound - offset
            }
            guard size >= header, size <= range.upperBound - offset else { break }
            // Atom names are four bytes in Latin letters ("©nam"), not always valid UTF-8.
            let name = String(data: Data(bytes[4..<8]), encoding: .isoLatin1) ?? ""
            found.append((name, (offset + header)..<(offset + size)))
            offset += size
        }
        return found
    }

    // MARK: Numbers

    /// 4 bytes of 7 bits each, how ID3 writes sizes.
    private static func synchsafe(_ bytes: [UInt8], _ index: Int) -> Int {
        guard index + 4 <= bytes.count else { return 0 }
        return bytes[index..<(index + 4)].reduce(0) { $0 << 7 | Int($1 & 0x7F) }
    }

    private static func bigEndian(_ bytes: [UInt8], _ index: Int, _ count: Int) -> Int {
        guard index + count <= bytes.count else { return 0 }
        return bytes[index..<(index + count)].reduce(0) { $0 << 8 | Int($1) }
    }
}

/// An APEv2 tag at the end of a file (before an ID3v1 tag when there is one). MP3Gain puts
/// its ReplayGain values in one.
nonisolated enum APETag {
    static func read(from url: URL) throws -> [CustomTags.Tag] {
        try readAll(from: url, includePictures: false).tags
    }

    static func readAll(from url: URL, includePictures: Bool) throws -> (tags: [CustomTags.Tag], covers: [(key: String, data: Data)]) {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let length = try handle.seekToEnd()
        for end in [length, length >= 128 ? length - 128 : 0] where end >= 32 {
            try handle.seek(toOffset: end - 32)
            guard let footer = try handle.read(upToCount: 32), footer.count == 32 else { continue }
            let bytes = [UInt8](footer)
            guard bytes.starts(with: Array("APETAGEX".utf8)) else { continue }
            let size = little(bytes, 12)
            let count = little(bytes, 16)
            guard size >= 32, size < 64_000_000, UInt64(size) <= end else { continue }
            try handle.seek(toOffset: end - UInt64(size))
            guard let body = try handle.read(upToCount: size - 32) else { continue }
            return items([UInt8](body), count: count, includePictures: includePictures)
        }
        return ([], [])
    }

    private static func items(_ bytes: [UInt8], count: Int, includePictures: Bool) -> (tags: [CustomTags.Tag], covers: [(key: String, data: Data)]) {
        var tags: [CustomTags.Tag] = []
        var covers: [(key: String, data: Data)] = []
        var index = 0
        for _ in 0..<min(count, 10_000) {
            guard index + 8 < bytes.count else { break }
            let size = little(bytes, index)
            let flags = little(bytes, index + 4)
            index += 8
            guard let zero = bytes[index...].firstIndex(of: 0) else { break }
            let key = String(decoding: bytes[index..<zero], as: UTF8.self)
            let start = zero + 1
            guard size >= 0, start + size <= bytes.count else { break }
            // Bits 1 and 2: 0 is text. (Covers are 1.) Several values are split by zeros.
            if flags >> 1 & 3 == 0 {
                let value = bytes[start..<(start + size)].split(separator: 0).map { String(decoding: $0, as: UTF8.self) }.joined(separator: ", ")
                if !value.isEmpty { tags.append((key, value)) }
            } else if flags >> 1 & 3 == 1, key.lowercased().hasPrefix("cover art") {
                // The file's name, a zero, then the picture.
                let data = bytes[start..<(start + size)].firstIndex(of: 0).map { Data(bytes[($0 + 1)..<(start + size)]) } ?? Data()
                covers.append((key.lowercased(), includePictures ? data : Data()))
            }
            index = start + size
        }
        return (tags, covers)
    }

    private static func little(_ bytes: [UInt8], _ index: Int) -> Int {
        Int(bytes[index]) | Int(bytes[index + 1]) << 8 | Int(bytes[index + 2]) << 16 | Int(bytes[index + 3]) << 24
    }
}

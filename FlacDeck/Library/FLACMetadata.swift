import Foundation

/// Reads a FLAC file's header blocks: stream info, Vorbis comments (the tags) and pictures.
/// Only the first few KB of the file are read (more when pictures are requested).
nonisolated struct FLACMetadata: Sendable {
    nonisolated struct Picture: Sendable {
        /// 3 is the front cover.
        var type: UInt32
        var mimeType: String
        var width: Int
        var height: Int
        var data: Data
    }

    enum ParseError: Error {
        case notFLAC
        case truncated
    }

    var sampleRate = 0
    var channels = 0
    var bitsPerSample = 0
    var totalSamples: Int64 = 0
    var md5 = Data()
    var vendor = ""
    /// Tag names are uppercased; a tag can appear more than once (several artists).
    var comments: [(key: String, value: String)] = []
    var pictureCount = 0
    var pictures: [Picture] = []

    static func read(from url: URL, includePictures: Bool) throws -> FLACMetadata {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var marker = try readExactly(handle, count: 4)
        if marker.starts(with: Array("ID3".utf8)) {
            // Some taggers put an ID3v2 tag in front of the FLAC stream. Skip it.
            let rest = try readExactly(handle, count: 6)
            let header = marker + rest
            let size = (Int(header[6]) & 0x7F) << 21 | (Int(header[7]) & 0x7F) << 14
                | (Int(header[8]) & 0x7F) << 7 | (Int(header[9]) & 0x7F)
            let footer = (header[5] & 0x10) != 0 ? 10 : 0
            try handle.seek(toOffset: UInt64(10 + size + footer))
            marker = try readExactly(handle, count: 4)
        }
        guard marker == Array("fLaC".utf8) else { throw ParseError.notFLAC }

        var metadata = FLACMetadata()
        var isLast = false
        while !isLast {
            let header = try readExactly(handle, count: 4)
            isLast = header[0] & 0x80 != 0
            let type = header[0] & 0x7F
            let length = Int(header[1]) << 16 | Int(header[2]) << 8 | Int(header[3])
            switch type {
            case 0:
                let block = try readExactly(handle, count: length)
                metadata.parseStreamInfo(block)
            case 4:
                let block = try readExactly(handle, count: length)
                metadata.parseVorbisComment(block)
            case 6:
                metadata.pictureCount += 1
                if includePictures {
                    let block = try readExactly(handle, count: length)
                    if let picture = parsePicture(block) {
                        metadata.pictures.append(picture)
                    }
                } else {
                    let offset = try handle.offset()
                    try handle.seek(toOffset: offset + UInt64(length))
                }
            case 127:
                throw ParseError.truncated
            default:
                let offset = try handle.offset()
                try handle.seek(toOffset: offset + UInt64(length))
            }
        }
        return metadata
    }

    private static func readExactly(_ handle: FileHandle, count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        guard let data = try handle.read(upToCount: count), data.count == count else {
            throw ParseError.truncated
        }
        return [UInt8](data)
    }

    // MARK: Blocks

    private mutating func parseStreamInfo(_ bytes: [UInt8]) {
        guard bytes.count >= 34 else { return }
        sampleRate = Int(bytes[10]) << 12 | Int(bytes[11]) << 4 | Int(bytes[12]) >> 4
        channels = Int((bytes[12] >> 1) & 0x07) + 1
        bitsPerSample = (Int(bytes[12] & 0x01) << 4 | Int(bytes[13]) >> 4) + 1
        totalSamples = Int64(bytes[13] & 0x0F) << 32 | Int64(bytes[14]) << 24 | Int64(bytes[15]) << 16
            | Int64(bytes[16]) << 8 | Int64(bytes[17])
        md5 = Data(bytes[18..<34])
    }

    /// Also the tags of Opus and Ogg Vorbis files, which are the same.
    mutating func parseVorbisComment(_ bytes: [UInt8]) {
        var index = 0
        func readUInt32() -> Int? {
            guard index + 4 <= bytes.count else { return nil }
            defer { index += 4 }
            return Int(bytes[index]) | Int(bytes[index + 1]) << 8 | Int(bytes[index + 2]) << 16 | Int(bytes[index + 3]) << 24
        }
        guard let vendorLength = readUInt32(), index + vendorLength <= bytes.count else { return }
        vendor = String(decoding: bytes[index..<(index + vendorLength)], as: UTF8.self)
        index += vendorLength
        guard let count = readUInt32() else { return }
        for _ in 0..<min(count, 10_000) {
            guard let length = readUInt32(), index + length <= bytes.count else { break }
            let entry = String(decoding: bytes[index..<(index + length)], as: UTF8.self)
            index += length
            if let equals = entry.firstIndex(of: "=") {
                let key = entry[..<equals].uppercased()
                let value = String(entry[entry.index(after: equals)...])
                comments.append((key: key, value: value))
            }
        }
    }

    static func parsePicture(_ bytes: [UInt8]) -> Picture? {
        var index = 0
        func readUInt32() -> Int? {
            guard index + 4 <= bytes.count else { return nil }
            defer { index += 4 }
            return Int(bytes[index]) << 24 | Int(bytes[index + 1]) << 16 | Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
        }
        guard let type = readUInt32(), let mimeLength = readUInt32(), index + mimeLength <= bytes.count else { return nil }
        let mime = String(decoding: bytes[index..<(index + mimeLength)], as: UTF8.self)
        index += mimeLength
        guard let descriptionLength = readUInt32(), index + descriptionLength <= bytes.count else { return nil }
        index += descriptionLength
        guard let width = readUInt32(), let height = readUInt32(), readUInt32() != nil, readUInt32() != nil,
              let dataLength = readUInt32(), index + dataLength <= bytes.count else { return nil }
        let data = Data(bytes[index..<(index + dataLength)])
        return Picture(type: UInt32(type), mimeType: mime, width: width, height: height, data: data)
    }

    // MARK: Tags

    func values(_ keys: String...) -> [String] {
        for key in keys {
            let found = comments.filter { $0.key == key }.map(\.value).filter { !$0.isEmpty }
            if !found.isEmpty { return found }
        }
        return []
    }

    func first(_ keys: String...) -> String {
        for key in keys {
            if let value = comments.first(where: { $0.key == key && !$0.value.isEmpty })?.value {
                return value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return ""
    }

    var lyrics: String? {
        let text = first("LYRICS", "UNSYNCEDLYRICS", "UNSYNCED LYRICS", "SYNCEDLYRICS")
        return text.isEmpty ? nil : text
    }

    var frontCover: Picture? {
        pictures.first(where: { $0.type == 3 }) ?? pictures.first
    }

    func tags(fileSize: Int64) -> TrackTags {
        var tags = TrackTags()
        tags.title = first("TITLE")
        tags.artist = values("ARTIST").joined(separator: ", ")
        tags.album = first("ALBUM")
        tags.albumArtist = first("ALBUMARTIST", "ALBUM ARTIST", "ALBUM_ARTIST")
        tags.genre = values("GENRE").joined(separator: ", ")
        tags.year = TrackTags.year(from: first("DATE", "YEAR", "ORIGINALDATE"))
        let track = TrackTags.numberPair(first("TRACKNUMBER"))
        tags.trackNumber = track.number
        tags.trackTotal = track.total ?? Int(first("TRACKTOTAL", "TOTALTRACKS"))
        let disc = TrackTags.numberPair(first("DISCNUMBER"))
        tags.discNumber = disc.number
        tags.discTotal = disc.total ?? Int(first("DISCTOTAL", "TOTALDISCS"))
        tags.sampleRate = sampleRate
        tags.channels = channels
        tags.bitDepth = bitsPerSample
        tags.duration = sampleRate > 0 ? Double(totalSamples) / Double(sampleRate) : 0
        tags.codec = "FLAC"
        tags.bitrate = tags.duration > 0 ? Int(Double(fileSize) * 8 / tags.duration / 1000) : nil
        tags.hasLyrics = lyrics != nil
        tags.hasArtwork = pictureCount > 0
        return tags
    }
}

/// Tags and audio facts of one file, whatever its format.
nonisolated struct TrackTags: Sendable {
    var title = ""
    var artist = ""
    var album = ""
    var albumArtist = ""
    var genre = ""
    var year: Int?
    var trackNumber: Int?
    var trackTotal: Int?
    var discNumber: Int?
    var discTotal: Int?
    var duration: Double = 0
    var sampleRate = 0
    var bitDepth = 0
    var channels = 0
    var codec = ""
    var bitrate: Int?
    var hasLyrics = false
    var hasArtwork = false

    /// "2019-05-03" → 2019
    static func year(from text: String) -> Int? {
        let digits = text.prefix(while: { $0.isNumber })
        guard digits.count >= 4, let year = Int(digits.prefix(4)), year > 1000 else { return nil }
        return year
    }

    /// "3/12" → (3, 12), "03" → (3, nil)
    static func numberPair(_ text: String) -> (number: Int?, total: Int?) {
        let parts = text.split(separator: "/", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let number = parts.first.flatMap { Int($0) }
        let total = parts.count > 1 ? Int(parts[1]) : nil
        return (number, total)
    }
}

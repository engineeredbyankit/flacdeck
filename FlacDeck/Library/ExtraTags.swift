import Foundation

/// Tags of the formats Apple's tag reader doesn't know (ExtraFormats): Vorbis comments in Opus
/// and Ogg Vorbis, APE tags in Monkey's Audio and WavPack, ID3 in DSD files. All of them end
/// up as if they were a FLAC file's, so the rest of FlacDeck reads one kind.
nonisolated enum ExtraTags {
    static func read(from url: URL, includePictures: Bool) -> FLACMetadata? {
        switch url.pathExtension.lowercased() {
        case "opus", "ogg", "oga": try? ogg(url)
        case "ape", "wv": try? ape(url, includePictures: includePictures)
        case "dsf", "dff": try? dsd(url)
        default: nil
        }
    }

    /// Tags and audio facts for the library. Nil when FlacDeck can't play the file.
    static func trackTags(of url: URL, fileSize: Int64) -> TrackTags? {
        let decoder: BlockDecoder
        do {
            guard let opened = try ExtraFormats.open(url) else { return nil }
            decoder = opened
        } catch {
            DebugLog.log("Can't read \(url.lastPathComponent): \(error.localizedDescription)")
            return nil
        }
        var tags = (read(from: url, includePictures: false) ?? FLACMetadata()).tags(fileSize: fileSize)
        tags.codec = decoder.codec
        tags.bitDepth = decoder.bitDepth
        tags.sampleRate = decoder.nativeSampleRate
        tags.channels = decoder.nativeChannels
        tags.duration = Double(decoder.lengthFrames) / decoder.sampleRate
        tags.bitrate = tags.duration > 0 ? Int(Double(fileSize) * 8 / tags.duration / 1000) : nil
        return tags
    }

    // MARK: Opus and Ogg Vorbis

    private static func ogg(_ url: URL) throws -> FLACMetadata? {
        let packets = try OggPackets(url: url)
        guard try packets.packet() != nil, let packet = try packets.packet() else { return nil }
        var metadata = FLACMetadata()
        if packet.starts(with: Array("OpusTags".utf8)) {
            metadata.parseVorbisComment(Array(packet.dropFirst(8)))
        } else if packet.starts(with: [3] + Array("vorbis".utf8)) {
            metadata.parseVorbisComment(Array(packet.dropFirst(7)))
        } else {
            return nil
        }
        // Covers are in a tag too, as text.
        for comment in metadata.comments where comment.key == "METADATA_BLOCK_PICTURE" {
            if let data = Data(base64Encoded: comment.value, options: .ignoreUnknownCharacters), let picture = FLACMetadata.parsePicture([UInt8](data)) {
                metadata.pictures.append(picture)
            }
        }
        metadata.pictureCount = metadata.pictures.count
        metadata.comments.removeAll { $0.key == "METADATA_BLOCK_PICTURE" }
        return metadata
    }

    // MARK: Monkey's Audio and WavPack

    private static func ape(_ url: URL, includePictures: Bool) throws -> FLACMetadata {
        let found = try APETag.readAll(from: url, includePictures: includePictures)
        var metadata = FLACMetadata()
        let names = ["TRACK": "TRACKNUMBER", "DISC": "DISCNUMBER", "MEDIA": "DISCNUMBER"]
        for tag in found.tags {
            let key = tag.key.uppercased()
            metadata.comments.append((names[key] ?? key, tag.value))
        }
        metadata.pictures = found.covers.map { cover in
            FLACMetadata.Picture(type: cover.key.contains("front") ? 3 : 0, mimeType: "", width: 0, height: 0, data: cover.data)
        }
        metadata.pictureCount = metadata.pictures.count
        return metadata
    }

    // MARK: DSD

    private static let id3Names = [
        "TIT2": "TITLE", "TPE1": "ARTIST", "TALB": "ALBUM", "TPE2": "ALBUMARTIST", "TCON": "GENRE", "TRCK": "TRACKNUMBER",
        "TPOS": "DISCNUMBER", "TDRC": "DATE", "TYER": "DATE", "TCOM": "COMPOSER",
        "TT2": "TITLE", "TP1": "ARTIST", "TAL": "ALBUM", "TP2": "ALBUMARTIST", "TCO": "GENRE", "TRK": "TRACKNUMBER",
        "TPA": "DISCNUMBER", "TYE": "DATE",
    ]

    private static func dsd(_ url: URL) throws -> FLACMetadata {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var metadata = FLACMetadata()
        guard let range = try DSDFile.read(handle).tag, range.count < 64_000_000 else { return metadata }
        try handle.seek(toOffset: range.lowerBound)
        guard let data = try handle.read(upToCount: range.count) else { return metadata }
        let tag = [UInt8](data)
        for frame in CustomTags.id3RawFrames(tag) {
            guard let encoding = frame.content.first else { continue }
            let rest = Array(frame.content.dropFirst())
            if let name = id3Names[frame.name] {
                // Several values are split by zeros.
                let text = CustomTags.decode(rest[...], encoding).split(separator: "\0").joined(separator: ", ")
                if !text.isEmpty { metadata.comments.append((name, text)) }
            } else if frame.name == "USLT" || frame.name == "ULT", rest.count > 3 {
                // A language, a description, then the words.
                if let (_, words) = CustomTags.split(Array(rest.dropFirst(3)), encoding) {
                    let text = CustomTags.decode(words, encoding)
                    if !text.isEmpty { metadata.comments.append(("LYRICS", text)) }
                }
            } else if frame.name == "APIC" {
                // The kind of picture file, a byte for what it shows, a description, the picture.
                if let (mime, after) = CustomTags.split(rest, 0), let type = after.first,
                   let (_, picture) = CustomTags.split(Array(after.dropFirst()), encoding), !picture.isEmpty {
                    metadata.pictures.append(.init(type: UInt32(type), mimeType: CustomTags.decode(mime, 0), width: 0, height: 0, data: Data(picture)))
                }
            }
        }
        metadata.pictureCount = metadata.pictures.count
        metadata.comments += CustomTags.id3Frames(tag).map { ($0.key.uppercased(), $0.value) }
        return metadata
    }
}

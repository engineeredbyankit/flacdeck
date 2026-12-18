import AVFoundation
import Foundation

/// Everything Get Info shows about a song's file: what it is, and its tags as they are in
/// the file right now (not the library's copy).
nonisolated struct SongInfo: Sendable {
    struct Line: Identifiable, Sendable {
        let id: Int
        let name: String
        let value: String
    }

    var file: [Line] = []
    var tags: [Line] = []
    /// Why the tags are missing, when the file can't be read.
    var problem: String?

    static func load(_ track: Track) async -> SongInfo {
        var info = SongInfo()
        let values = try? track.url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values?.fileSize.map(Int64.init) ?? track.fileSize
        func add(_ name: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            info.file.append(Line(id: info.file.count, name: name, value: value))
        }
        add("Format", formatName(track))
        add("Sample rate", track.sampleRate > 0 ? Format.sampleRate(Double(track.sampleRate)) : nil)
        add("Bit depth", track.bitDepth > 0 ? "\(track.bitDepth)-bit" : (track.codec.hasPrefix("DSD") ? "1-bit" : "None, the format is lossy"))
        add("Channels", track.channels == 1 ? "Mono" : (track.channels == 2 ? "Stereo" : (track.channels > 0 ? "\(track.channels)" : nil)))
        add("Bitrate", track.bitrate.map { "\($0.formatted()) kbps" })
        add("Length", Format.time(track.duration))
        add("File size", "\(size.formatted(.byteCount(style: .file))) (\(size.formatted()) bytes)")
        add("Changed", values?.contentModificationDate?.formatted(date: .long, time: .shortened))
        add("Path", track.filePath)
        if let cue = track.cuePart {
            add("CUE sheet", cue.sheet == track.filePath ? "In the file's tags" : cue.sheet)
            add("Part of the file", "\(Format.time(cue.start)) to \(cue.end.map(Format.time) ?? "the end"), song \(cue.number)")
        }

        guard FileManager.default.isReadableFile(atPath: track.filePath) else {
            info.problem = "The file isn't there right now, so its tags can't be read."
            return info
        }
        var tags: [(String, String)] = []
        let custom = CustomTags.read(from: track.url)
        if track.url.pathExtension.lowercased() != "flac", !ExtraFormats.contains(track.url) {
            tags = await appleTags(track.url)
        }
        tags += custom.map { (tagName($0.key), $0.value) }
        info.tags = tags.enumerated().map { Line(id: $0.offset, name: $0.element.0, value: shortened($0.element.1)) }
        return info
    }

    private static func formatName(_ track: Track) -> String {
        switch track.codec {
        case "FLAC": "FLAC (lossless)"
        case "ALAC": "Apple Lossless (ALAC)"
        case "WAV", "AIFF", "PCM": "\(track.codec) (uncompressed)"
        case "WavPack": "WavPack (lossless)"
        case "APE": "Monkey's Audio (lossless)"
        case let dsd where dsd.hasPrefix("DSD"): "\(dsd), played as PCM"
        case "MP3", "AAC", "Opus", "Vorbis": "\(track.codec) (lossy)"
        default: track.codec
        }
    }

    /// A long text (lyrics) is cut: Now Playing shows lyrics in full.
    private static func shortened(_ value: String) -> String {
        value.count > 600 ? value.prefix(600) + "… (\(value.count.formatted()) characters)" : value
    }

    /// The tags Apple's reader knows, for everything but FLAC.
    private static func appleTags(_ url: URL) async -> [(String, String)] {
        guard let items = try? await AVURLAsset(url: url).load(.metadata) else { return [] }
        var tags: [(String, String)] = []
        for item in items {
            guard let identifier = item.identifier?.rawValue else { continue }
            // "itsk/%A9gen" → "©gen"
            let code = (identifier.split(separator: "/", maxSplits: 1).last.map(String.init) ?? identifier)
                .replacingOccurrences(of: "%A9", with: "©")
            // TXXX and "----" items are read by CustomTags, with their names.
            if code.hasPrefix("TXX") || code.contains("com.apple.iTunes") { continue }
            if item.commonKey == .commonKeyArtwork {
                let size = ((try? await item.load(.dataValue)) ?? nil)?.count ?? 0
                tags.append(("Cover", size > 0 ? "Yes, \(size.formatted(.byteCount(style: .file)))" : "Yes"))
                continue
            }
            guard let value = (try? await item.load(.stringValue)) ?? nil, !value.isEmpty else {
                if let pair = await AVTagReader.numberPair(of: item) {
                    tags.append((appleNames[code] ?? code, pair))
                }
                continue
            }
            let name = item.commonKey.flatMap { commonNames[$0.rawValue] } ?? appleNames[code] ?? code
            // The same tag can come twice, under Apple's name and the format's own.
            if !tags.contains(where: { $0.0 == name && $0.1 == value }) {
                tags.append((name, value))
            }
        }
        return tags
    }

    private static let commonNames = [
        "title": "Title", "artist": "Artist", "albumName": "Album", "creationDate": "Date", "type": "Genre",
        "creator": "Composer", "software": "Encoder", "copyrights": "Copyright", "description": "Description",
    ]
    private static let appleNames = [
        "TPE2": "Album artist", "TRCK": "Track", "TPOS": "Disc", "TCON": "Genre", "TCOM": "Composer", "TBPM": "BPM",
        "USLT": "Lyrics", "COMM": "Comment", "TSRC": "ISRC", "TENC": "Encoded by", "TSSE": "Encoder", "TYER": "Year",
        "TDRC": "Date", "TCOP": "Copyright", "TPUB": "Label",
        "aART": "Album artist", "trkn": "Track", "disk": "Disc", "©gen": "Genre", "©wrt": "Composer", "©too": "Encoder",
        "©lyr": "Lyrics", "©cmt": "Comment", "©day": "Date", "cprt": "Copyright", "tmpo": "BPM", "gnre": "Genre",
    ]

    /// "ALBUMARTIST" → "Album artist". A name that isn't a common one stays as it is.
    private static func tagName(_ key: String) -> String {
        flacNames[key.uppercased()] ?? key
    }

    private static let flacNames = [
        "TITLE": "Title", "ARTIST": "Artist", "ALBUM": "Album", "ALBUMARTIST": "Album artist", "ALBUM ARTIST": "Album artist",
        "GENRE": "Genre", "DATE": "Date", "YEAR": "Year", "TRACKNUMBER": "Track", "TRACKTOTAL": "Tracks", "TOTALTRACKS": "Tracks",
        "DISCNUMBER": "Disc", "DISCTOTAL": "Discs", "TOTALDISCS": "Discs", "COMPOSER": "Composer", "LYRICIST": "Lyricist",
        "PERFORMER": "Performer", "CONDUCTOR": "Conductor", "COMMENT": "Comment", "DESCRIPTION": "Description", "LYRICS": "Lyrics",
        "UNSYNCEDLYRICS": "Lyrics", "COPYRIGHT": "Copyright", "ISRC": "ISRC", "LABEL": "Label", "PUBLISHER": "Publisher",
        "ORGANIZATION": "Label", "ENCODER": "Encoder", "BPM": "BPM", "UPC": "UPC", "BARCODE": "Barcode",
    ]
}

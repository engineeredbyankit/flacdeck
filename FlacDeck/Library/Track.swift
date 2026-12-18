import Foundation
import GRDB

/// One song in the library, stored in the `track` table.
nonisolated struct Track: Codable, Hashable, Identifiable, Sendable {
    var rowID: Int64?
    var path: String
    var folder: String
    var fileName: String
    var fileSize: Int64
    var modifiedAt: Double
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var genre: String
    var year: Int?
    var trackNumber: Int?
    var trackTotal: Int?
    var discNumber: Int?
    var discTotal: Int?
    var duration: Double
    var sampleRate: Int
    var bitDepth: Int
    var channels: Int
    var codec: String
    var bitrate: Int?
    var hasEmbeddedLyrics: Bool
    var hasArtwork: Bool
    var addedAt: Double
    /// A song of a CUE sheet: the part of the file it is, in seconds (no end: to the end of the
    /// file), and the sheet. Its `path` is then "Album.flac#cue03" (CueFiles.songPath).
    var cueStart: Double?
    var cueEnd: Double?
    var cueFile: String?

    var id: Int64 { rowID ?? 0 }
    /// The audio file: the path, but for a song of a CUE sheet, whose path has its number added.
    var filePath: String { cueStart == nil ? path : CueFiles.filePath(path) }
    var url: URL { URL(fileURLWithPath: filePath) }
    /// The album it's on, nil without one. With its folder, since two albums can have the same
    /// name, and with the folder above for an album whose discs have a folder each.
    var albumInFolder: String? {
        guard !album.isEmpty else { return nil }
        let folder = url.deletingLastPathComponent()
        let home = discNumber ?? 1 > 1 || discTotal ?? 1 > 1 ? folder.deletingLastPathComponent() : folder
        return "\(album)\n\(home.path(percentEncoded: false))"
    }
    var cuePart: CuePart? {
        cueStart.map { CuePart(number: trackNumber ?? 0, start: $0, end: cueEnd, sheet: cueFile ?? filePath) }
    }

    enum CodingKeys: String, CodingKey {
        case rowID = "id"
        case path, folder, fileName, fileSize, modifiedAt, title, artist, album, albumArtist, genre, year
        case trackNumber, trackTotal, discNumber, discTotal, duration, sampleRate, bitDepth, channels
        case codec, bitrate, hasEmbeddedLyrics, hasArtwork, addedAt
        case cueStart, cueEnd, cueFile
    }
}

nonisolated extension Track: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "track"

    mutating func didInsert(_ inserted: InsertionSuccess) {
        rowID = inserted.rowID
    }
}

nonisolated extension Track {
    /// False for a song opened from Finder that isn't in a music folder: it plays, but it has
    /// no row in the library (its id is below zero), so no playlists, favorites or history.
    var isInLibrary: Bool { (rowID ?? 0) > 0 }

    var displayArtist: String {
        if !artist.isEmpty { return artist }
        if !albumArtist.isEmpty { return albumArtist }
        return "Unknown Artist"
    }

    var displayAlbum: String {
        album.isEmpty ? "Unknown Album" : album
    }

    /// "FLAC 24/96", "ALAC 16/44.1", "MP3 320k", "DSD64"
    /// Better than a CD: more than 16 bits, a sample rate above 48 kHz, or DSD.
    var isHiRes: Bool {
        bitDepth > 16 || sampleRate > 48_000 || codec.hasPrefix("DSD")
    }

    var formatSummary: String {
        if codec.hasPrefix("DSD") { return codec }
        if bitDepth > 0 && sampleRate > 0 {
            return "\(codec) \(bitDepth)/\(Format.shortRate(sampleRate))"
        }
        if let bitrate, bitrate > 0 {
            return "\(codec) \(bitrate)k"
        }
        return codec
    }

    /// Disc and track number order for a folder or an album, songs without numbers last.
    var discTrackOrder: Int {
        (discNumber ?? 1) * 10_000 + (trackNumber ?? 9_999)
    }

    /// Lowercased, accent-free text that search matches against.
    var searchText: String {
        let folderName = (folder as NSString).lastPathComponent
        return [title, artist, albumArtist, album, genre, fileName, folderName]
            .joined(separator: " ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

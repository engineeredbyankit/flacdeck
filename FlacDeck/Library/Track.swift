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

    var id: Int64 { rowID ?? 0 }
    var url: URL { URL(fileURLWithPath: path) }

    enum CodingKeys: String, CodingKey {
        case rowID = "id"
        case path, folder, fileName, fileSize, modifiedAt, title, artist, album, albumArtist, genre, year
        case trackNumber, trackTotal, discNumber, discTotal, duration, sampleRate, bitDepth, channels
        case codec, bitrate, hasEmbeddedLyrics, hasArtwork, addedAt
    }
}

nonisolated extension Track: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "track"

    mutating func didInsert(_ inserted: InsertionSuccess) {
        rowID = inserted.rowID
    }
}

nonisolated extension Track {
    var displayArtist: String {
        if !artist.isEmpty { return artist }
        if !albumArtist.isEmpty { return albumArtist }
        return "Unknown Artist"
    }

    var displayAlbum: String {
        album.isEmpty ? "Unknown Album" : album
    }

    /// "FLAC 24/96", "ALAC 16/44.1", "MP3 320k"
    var formatSummary: String {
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

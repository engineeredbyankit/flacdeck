import Foundation
import GRDB

/// Where a queue came from, so Home can offer "Jump back in".
nonisolated enum PlayContext: Hashable, Sendable, Codable {
    case folder(String)
    case playlist(Int64)
    case album(String)
    case artist(String)
    case allSongs
    case favorites
    case search
    case home

    /// How it's stored in the `play` table.
    var key: String {
        switch self {
        case .folder(let path): "folder:" + path
        case .playlist(let id): "playlist:\(id)"
        case .album(let id): "album:" + id
        case .artist(let id): "artist:" + id
        case .allSongs: "allSongs"
        case .favorites: "favorites"
        case .search: "search"
        case .home: "home"
        }
    }

    init?(key: String) {
        if key.hasPrefix("folder:") {
            self = .folder(String(key.dropFirst("folder:".count)))
        } else if key.hasPrefix("playlist:"), let id = Int64(key.dropFirst("playlist:".count)) {
            self = .playlist(id)
        } else if key.hasPrefix("album:") {
            self = .album(String(key.dropFirst("album:".count)))
        } else if key.hasPrefix("artist:") {
            self = .artist(String(key.dropFirst("artist:".count)))
        } else {
            switch key {
            case "allSongs": self = .allSongs
            case "favorites": self = .favorites
            case "search": self = .search
            case "home": self = .home
            default: return nil
            }
        }
    }
}

/// One listen. `counted` means it was long enough to count as a play
/// (30 seconds, or half of a song shorter than a minute).
nonisolated struct PlayRecord: Codable, Sendable, FetchableRecord, PersistableRecord {
    var rowID: Int64?
    var path: String
    var playedAt: Double
    var seconds: Double
    var counted: Bool
    var context: String?

    enum CodingKeys: String, CodingKey {
        case rowID = "id"
        case path, playedAt, seconds, counted, context
    }

    static let databaseTableName = "play"
}

nonisolated struct Playlist: Codable, Hashable, Identifiable, Sendable, FetchableRecord, MutablePersistableRecord {
    var rowID: Int64?
    var name: String
    var createdAt: Double
    var updatedAt: Double

    var id: Int64 { rowID ?? 0 }

    enum CodingKeys: String, CodingKey {
        case rowID = "id"
        case name, createdAt, updatedAt
    }

    static let databaseTableName = "playlist"

    mutating func didInsert(_ inserted: InsertionSuccess) {
        rowID = inserted.rowID
    }
}

/// A song in a playlist, kept by file path so it survives rescans.
nonisolated struct PlaylistItem: Codable, Sendable, FetchableRecord, PersistableRecord {
    var rowID: Int64?
    var playlistID: Int64
    var path: String
    var position: Int
    var addedAt: Double

    enum CodingKeys: String, CodingKey {
        case rowID = "id"
        case playlistID, path, position, addedAt
    }

    static let databaseTableName = "playlistItem"
}

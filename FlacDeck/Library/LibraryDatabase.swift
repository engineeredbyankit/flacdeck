import Foundation
import GRDB

/// The library index: one SQLite file in Application Support.
nonisolated final class LibraryDatabase: Sendable {
    nonisolated struct FileStamp: Sendable {
        let id: Int64
        let size: Int64
        let modifiedAt: Double
        let addedAt: Double
    }

    let pool: DatabasePool

    init(url: URL) throws {
        var configuration = Configuration()
        configuration.label = "Library"
        pool = try DatabasePool(path: url.path(percentEncoded: false), configuration: configuration)
        try Self.migrator.migrate(pool)
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1-tracks") { db in
            try db.create(table: "track") { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("path", .text).notNull().unique()
                table.column("folder", .text).notNull().indexed()
                table.column("fileName", .text).notNull()
                table.column("fileSize", .integer).notNull()
                table.column("modifiedAt", .double).notNull()
                table.column("title", .text).notNull()
                table.column("artist", .text).notNull()
                table.column("album", .text).notNull()
                table.column("albumArtist", .text).notNull()
                table.column("genre", .text).notNull()
                table.column("year", .integer)
                table.column("trackNumber", .integer)
                table.column("trackTotal", .integer)
                table.column("discNumber", .integer)
                table.column("discTotal", .integer)
                table.column("duration", .double).notNull()
                table.column("sampleRate", .integer).notNull()
                table.column("bitDepth", .integer).notNull()
                table.column("channels", .integer).notNull()
                table.column("codec", .text).notNull()
                table.column("bitrate", .integer)
                table.column("hasEmbeddedLyrics", .boolean).notNull()
                table.column("hasArtwork", .boolean).notNull()
                table.column("addedAt", .double).notNull()
            }
        }
        migrator.registerMigration("v2-history-playlists") { db in
            try db.create(table: "play") { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("path", .text).notNull().indexed()
                table.column("playedAt", .double).notNull().indexed()
                table.column("seconds", .double).notNull()
                table.column("counted", .boolean).notNull()
                table.column("context", .text)
            }
            try db.create(table: "playlist") { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("name", .text).notNull()
                table.column("createdAt", .double).notNull()
                table.column("updatedAt", .double).notNull()
            }
            try db.create(table: "playlistItem") { table in
                table.autoIncrementedPrimaryKey("id")
                table.column("playlistID", .integer).notNull().indexed()
                    .references("playlist", onDelete: .cascade)
                table.column("path", .text).notNull()
                table.column("position", .integer).notNull()
                table.column("addedAt", .double).notNull()
            }
        }
        return migrator
    }

    func allTracks() throws -> [Track] {
        try pool.read { db in
            try Track.fetchAll(db)
        }
    }

    /// Size and date of every known file, to spot new and changed files without reading tags.
    func fileStamps() throws -> [String: FileStamp] {
        try pool.read { db in
            var stamps: [String: FileStamp] = [:]
            let rows = try Row.fetchCursor(db, sql: "SELECT id, path, fileSize, modifiedAt, addedAt FROM track")
            while let row = try rows.next() {
                let path: String = row["path"]
                stamps[path] = FileStamp(id: row["id"], size: row["fileSize"], modifiedAt: row["modifiedAt"], addedAt: row["addedAt"])
            }
            return stamps
        }
    }

    func save(_ tracks: [Track]) throws {
        guard !tracks.isEmpty else { return }
        try pool.write { db in
            for var track in tracks {
                if track.rowID == nil {
                    try track.insert(db)
                } else {
                    try track.update(db)
                }
            }
        }
    }

    func deleteTracks(ids: [Int64]) throws {
        guard !ids.isEmpty else { return }
        try pool.write { db in
            _ = try Track.deleteAll(db, keys: ids)
        }
    }
}

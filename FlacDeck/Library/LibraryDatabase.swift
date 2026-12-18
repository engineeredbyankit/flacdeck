import Foundation
import GRDB

/// The library index: one SQLite file in Application Support.
nonisolated final class LibraryDatabase: Sendable {
    nonisolated struct FileStamp: Sendable {
        let id: Int64
        let size: Int64
        let modifiedAt: Double
        let addedAt: Double
        /// The CUE sheet the song came from, nil for a song with a file of its own.
        var cueFile: String?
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
        migrator.registerMigration("v3-favorites") { db in
            try db.create(table: "favorite") { table in
                table.column("path", .text).notNull().primaryKey()
                table.column("addedAt", .double).notNull()
            }
        }
        migrator.registerMigration("v4-cue") { db in
            try db.alter(table: "track") { table in
                table.add(column: "cueStart", .double)
                table.add(column: "cueEnd", .double)
                table.add(column: "cueFile", .text)
            }
            // Long files can have a CUE sheet in their tags: the next scan reads them again.
            try db.execute(sql: "UPDATE track SET modifiedAt = 0 WHERE duration > 1200")
        }
        migrator.registerMigration("v5-scanned-gain") { db in
            try db.create(table: "scannedGain") { table in
                table.primaryKey("path", .text)
                table.column("fileSize", .integer).notNull()
                table.column("modifiedAt", .double).notNull()
                table.column("trackGain", .double).notNull()
                table.column("trackPeak", .double).notNull()
                table.column("albumGain", .double)
                table.column("albumPeak", .double)
            }
        }
        return migrator
    }

    func scannedGains() throws -> [ScannedGain] {
        try pool.read { try ScannedGain.fetchAll($0) }
    }

    func save(_ gains: [ScannedGain]) throws {
        try pool.write { db in
            for gain in gains {
                try gain.save(db)
            }
        }
    }

    func allTracks() throws -> [Track] {
        try pool.read { db in
            try Track.fetchAll(db)
        }
    }

    /// Size and date of every known file in a music folder, to spot new and changed files
    /// without reading tags.
    func fileStamps(under folder: String) throws -> [String: FileStamp] {
        let range = Self.pathRange(under: folder)
        return try pool.read { db in
            var stamps: [String: FileStamp] = [:]
            let rows = try Row.fetchCursor(db, sql: "SELECT id, path, fileSize, modifiedAt, addedAt, cueFile FROM track WHERE path >= ? AND path < ?",
                                           arguments: [range.from, range.to])
            while let row = try rows.next() {
                let path: String = row["path"]
                stamps[path] = FileStamp(id: row["id"], size: row["fileSize"], modifiedAt: row["modifiedAt"], addedAt: row["addedAt"], cueFile: row["cueFile"])
            }
            return stamps
        }
    }

    /// Every path inside `folder` sorts between these two: "folder/" and "folder0" ('0' comes
    /// right after '/'). SQLite compares text byte by byte, so this finds them with the path index.
    static func pathRange(under folder: String) -> (from: String, to: String) {
        let base = folder == "/" ? "" : folder
        return (base + "/", base + "0")
    }

    /// Removes the songs of a music folder that was taken out of the library.
    @discardableResult
    func deleteTracks(under folder: String) throws -> Int {
        let range = Self.pathRange(under: folder)
        return try pool.write { db in
            try db.execute(sql: "DELETE FROM track WHERE path >= ? AND path < ?", arguments: [range.from, range.to])
            return db.changesCount
        }
    }

    /// Songs that aren't in any of `folders`, like the songs of a folder removed while
    /// FlacDeck was closed.
    func trackIDs(outside folders: [String]) throws -> [Int64] {
        let prefixes = folders.map { $0 == "/" ? "/" : $0 + "/" }
        return try pool.read { db in
            var ids: [Int64] = []
            let rows = try Row.fetchCursor(db, sql: "SELECT id, path FROM track")
            while let row = try rows.next() {
                let path: String = row["path"]
                if !prefixes.contains(where: { path.hasPrefix($0) }) {
                    ids.append(row["id"])
                }
            }
            return ids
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
            // In parts, so a big removal stays under SQLite's limit of values per statement.
            for start in stride(from: 0, to: ids.count, by: 500) {
                _ = try Track.deleteAll(db, keys: Array(ids[start..<min(start + 500, ids.count)]))
            }
        }
    }
}

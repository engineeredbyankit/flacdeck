import Foundation
import GRDB
import Observation

/// A song marked with the heart. Kept by file path, like the songs in a playlist, so it
/// survives rescans and comes back when its drive does.
nonisolated struct Favorite: Codable, Sendable, FetchableRecord, PersistableRecord {
    var path: String
    var addedAt: Double

    static let databaseTableName = "favorite"
}

/// The songs marked with the heart, newest first.
@Observable
final class FavoritesModel {
    private(set) var paths: [String] = []
    private var lookup: Set<String> = []
    @ObservationIgnored private var database: LibraryDatabase?

    func attach(_ database: LibraryDatabase?) {
        self.database = database
        reload()
    }

    private func reload() {
        guard let database else { return }
        do {
            paths = try database.pool.read { db in
                try Favorite.order(Column("addedAt").desc, Column("rowid").desc).fetchAll(db).map(\.path)
            }
            lookup = Set(paths)
        } catch {
            DebugLog.log("Couldn't load favorites: \(error)")
        }
    }

    func contains(_ track: Track) -> Bool {
        lookup.contains(track.path)
    }

    /// The favorites that are in the library right now, newest first.
    func tracks(library: LibraryModel) -> [Track] {
        paths.compactMap { library.track(path: $0) }
    }

    /// The heart button.
    func toggle(_ track: Track) {
        set(!contains(track), for: [track])
    }

    /// Adds or removes songs. Added together, they keep their order in the list. Songs opened
    /// from outside the library are skipped: they have nothing to come back to.
    func set(_ favorite: Bool, for tracks: [Track]) {
        guard let database else { return }
        let changing = tracks.filter { $0.isInLibrary && contains($0) != favorite }.map(\.path)
        guard !changing.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        do {
            try database.pool.write { db in
                if favorite {
                    // The list is newest first, so the first of several goes in last.
                    for path in changing.reversed() {
                        try Favorite(path: path, addedAt: now).insert(db, onConflict: .ignore)
                    }
                } else {
                    for path in changing {
                        try db.execute(sql: "DELETE FROM favorite WHERE path = ?", arguments: [path])
                    }
                }
            }
        } catch {
            DebugLog.log("Couldn't save favorites: \(error)")
        }
        reload()
    }
}

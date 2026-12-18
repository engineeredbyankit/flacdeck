import Foundation
import GRDB
import Observation
import SwiftUI

/// A song at its place in a playlist. A playlist can have the same song twice (a saved Up
/// Next, an imported playlist), so the path alone doesn't tell two rows apart.
nonisolated struct PlaylistRow: Identifiable, Sendable {
    /// The path, with a number after it from the second time the song comes up.
    let id: String
    /// Its place in the playlist's full order, songs that aren't in the library included.
    let index: Int
    let track: Track
}

/// Playlists made by hand. Songs are kept by file path, in the order you put them.
@Observable
final class PlaylistModel {
    private(set) var playlists: [Playlist] = []
    /// Playlist id → song paths, in order.
    private(set) var items: [Int64: [String]] = [:]
    /// Called after any change, for the desktop widget's playlist list.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var database: LibraryDatabase?

    func attach(_ database: LibraryDatabase?) {
        self.database = database
        reload()
    }

    private func reload() {
        guard let database else { return }
        do {
            let loaded = try database.pool.read { db -> ([Playlist], [PlaylistItem]) in
                let lists = try Playlist.fetchAll(db)
                let rows = try PlaylistItem.order(Column("playlistID"), Column("position")).fetchAll(db)
                return (lists, rows)
            }
            playlists = loaded.0.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            items = Dictionary(grouping: loaded.1, by: \.playlistID).mapValues { $0.map(\.path) }
        } catch {
            DebugLog.log("Couldn't load playlists: \(error)")
        }
        onChange?()
    }

    func playlist(id: Int64) -> Playlist? {
        playlists.first { $0.id == id }
    }

    func paths(in id: Int64) -> [String] {
        items[id] ?? []
    }

    /// The playlist's songs that are still in the library, in order.
    func tracks(in id: Int64, library: LibraryModel) -> [Track] {
        paths(in: id).compactMap { library.track(path: $0) }
    }

    /// The same songs as `tracks(in:library:)`, with their places in the playlist.
    func rows(in id: Int64, library: LibraryModel) -> [PlaylistRow] {
        var seen: [String: Int] = [:]
        return paths(in: id).enumerated().compactMap { index, path in
            let count = (seen[path] ?? 0) + 1
            seen[path] = count
            guard let track = library.track(path: path) else { return nil }
            return PlaylistRow(id: count == 1 ? path : "\(path)\n\(count)", index: index, track: track)
        }
    }

    /// "Road trip", or "Road trip 2" if that name is taken.
    func uniqueName(_ name: String) -> String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "New Playlist" : name.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = Set(playlists.map { $0.name.lowercased() })
        if !taken.contains(base.lowercased()) {
            return base
        }
        var number = 2
        while taken.contains("\(base) \(number)".lowercased()) {
            number += 1
        }
        return "\(base) \(number)"
    }

    @discardableResult
    func create(named name: String, paths: [String] = []) -> Int64? {
        guard let database else { return nil }
        let now = Date().timeIntervalSince1970
        let draft = Playlist(rowID: nil, name: uniqueName(name), createdAt: now, updatedAt: now)
        do {
            let saved = try database.pool.write { db -> Playlist in
                let saved = try draft.inserted(db)
                for (index, path) in paths.enumerated() {
                    try PlaylistItem(rowID: nil, playlistID: saved.id, path: path, position: index, addedAt: now).insert(db)
                }
                return saved
            }
            reload()
            DebugLog.log("Made playlist “\(saved.name)” with \(paths.count) songs")
            return saved.id
        } catch {
            DebugLog.log("Couldn't make a playlist: \(error)")
            return nil
        }
    }

    func rename(_ id: Int64, to name: String) {
        guard let database, var playlist = playlist(id: id) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != playlist.name else { return }
        playlist.name = trimmed
        playlist.updatedAt = Date().timeIntervalSince1970
        let updated = playlist
        _ = try? database.pool.write { db in
            try updated.update(db)
        }
        reload()
    }

    func delete(_ id: Int64) {
        guard let database else { return }
        _ = try? database.pool.write { db in
            try db.execute(sql: "DELETE FROM playlistItem WHERE playlistID = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM playlist WHERE id = ?", arguments: [id])
        }
        reload()
    }

    /// Adds songs to the end. Songs already in the playlist are skipped.
    func add(paths newPaths: [String], to id: Int64) {
        let existing = Set(paths(in: id))
        var seen = Set<String>()
        let fresh = newPaths.filter { !existing.contains($0) && seen.insert($0).inserted }
        guard !fresh.isEmpty else { return }
        save(paths(in: id) + fresh, in: id)
    }

    /// Takes out the songs at these places in the playlist's full order (PlaylistRow.index).
    func remove(at places: IndexSet, from id: Int64) {
        guard !places.isEmpty else { return }
        save(paths(in: id).enumerated().filter { !places.contains($0.offset) }.map(\.element), in: id)
    }

    func move(from source: IndexSet, to destination: Int, in id: Int64) {
        var list = paths(in: id)
        list.move(fromOffsets: source, toOffset: destination)
        save(list, in: id)
    }

    /// Writes the playlist's whole order (playlists are short, so this stays fast).
    private func save(_ list: [String], in id: Int64) {
        guard let database else { return }
        let now = Date().timeIntervalSince1970
        let addedAt = Dictionary((try? database.pool.read { db in
            try PlaylistItem.filter(Column("playlistID") == id).fetchAll(db)
        })?.map { ($0.path, $0.addedAt) } ?? [], uniquingKeysWith: { first, _ in first })
        do {
            try database.pool.write { db in
                try db.execute(sql: "DELETE FROM playlistItem WHERE playlistID = ?", arguments: [id])
                for (index, path) in list.enumerated() {
                    try PlaylistItem(rowID: nil, playlistID: id, path: path, position: index, addedAt: addedAt[path] ?? now).insert(db)
                }
                try db.execute(sql: "UPDATE playlist SET updatedAt = ? WHERE id = ?", arguments: [now, id])
            }
        } catch {
            DebugLog.log("Couldn't save playlist \(id): \(error)")
        }
        reload()
    }
}

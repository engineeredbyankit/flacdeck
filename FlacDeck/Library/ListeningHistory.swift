import Foundation
import GRDB
import Observation

nonisolated struct DayListening: Identifiable, Sendable {
    var id: Int
    var label: String
    var seconds: Double
    var isToday: Bool
    var isFuture: Bool
}

nonisolated struct PlayCount: Sendable {
    var path: String
    var count: Int
}

nonisolated struct RecentPlay: Sendable {
    var path: String
    var playedAt: Double
}

nonisolated struct RecentContext: Sendable {
    var context: PlayContext
    var playedAt: Double
}

/// What Home shows: this week's listening and the history lists.
nonisolated struct ListeningSummary: Sendable {
    var days: [DayListening] = []
    var weekSeconds: Double = 0
    var weekPlays = 0
    var recent: [RecentPlay] = []
    var mostPlayed: [PlayCount] = []
    var contexts: [RecentContext] = []
    var totalPlays = 0
}

/// Every listen goes in the `play` table; Home reads its summary from here.
@Observable
final class ListeningHistory {
    private(set) var summary = ListeningSummary()
    @ObservationIgnored private var database: LibraryDatabase?
    /// Counts refreshes, so an older summary that finishes late never replaces a newer one.
    @ObservationIgnored private var refreshGeneration = 0

    func attach(_ database: LibraryDatabase?) {
        self.database = database
        refresh()
    }

    /// Listens under 5 seconds (skips) aren't kept at all.
    func record(path: String, seconds: Double, duration: Double, context: PlayContext?) {
        guard let database, seconds >= 5 else { return }
        let counted = seconds >= 30 || (duration > 0 && duration < 60 && seconds >= duration / 2)
        let record = PlayRecord(rowID: nil, path: path, playedAt: Date().timeIntervalSince1970,
                                seconds: seconds, counted: counted, context: context?.key)
        do {
            try database.pool.write { db in
                try record.insert(db)
            }
        } catch {
            DebugLog.log("Couldn't save a play: \(error)")
        }
        refresh()
    }

    func clear() {
        guard let database else { return }
        _ = try? database.pool.write { db in
            try db.execute(sql: "DELETE FROM play")
        }
        refresh()
    }

    func refresh() {
        guard let database else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        Task {
            let computed = await Task.detached(priority: .utility) { () -> ListeningSummary? in
                do {
                    return try Self.compute(database)
                } catch {
                    return nil
                }
            }.value
            if let computed, generation == refreshGeneration {
                summary = computed
            }
        }
    }

    nonisolated private static func compute(_ database: LibraryDatabase) throws -> ListeningSummary {
        let calendar = Calendar.current
        let now = Date()
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
        let todayIndex = calendar.dateComponents([.day], from: weekStart, to: now).day ?? 0
        let labeler = DateFormatter()
        labeler.locale = .current
        labeler.setLocalizedDateFormatFromTemplate("EEE")

        return try database.pool.read { db in
            var summary = ListeningSummary()
            var perDay = [Double](repeating: 0, count: 7)
            var plays = 0
            let rows = try Row.fetchAll(db, sql: "SELECT playedAt, seconds, counted FROM play WHERE playedAt >= ?",
                                        arguments: [weekStart.timeIntervalSince1970])
            for row in rows {
                let playedAt: Double = row["playedAt"]
                let seconds: Double = row["seconds"]
                let counted: Bool = row["counted"]
                let day = calendar.dateComponents([.day], from: weekStart, to: Date(timeIntervalSince1970: playedAt)).day ?? 0
                if (0..<7).contains(day) {
                    perDay[day] += seconds
                }
                if counted {
                    plays += 1
                }
            }
            summary.days = (0..<7).map { index in
                let date = calendar.date(byAdding: .day, value: index, to: weekStart) ?? weekStart
                return DayListening(id: index, label: labeler.string(from: date), seconds: perDay[index],
                                    isToday: index == todayIndex, isFuture: index > todayIndex)
            }
            summary.weekSeconds = perDay.reduce(0, +)
            summary.weekPlays = plays

            summary.recent = try Row.fetchAll(db, sql: """
                SELECT path, MAX(playedAt) AS last FROM play GROUP BY path ORDER BY last DESC LIMIT 30
                """).map { row in
                RecentPlay(path: row["path"], playedAt: row["last"])
            }
            summary.mostPlayed = try Row.fetchAll(db, sql: """
                SELECT path, COUNT(*) AS plays, MAX(playedAt) AS last FROM play WHERE counted = 1
                GROUP BY path ORDER BY plays DESC, last DESC LIMIT 30
                """).map { row in
                PlayCount(path: row["path"], count: row["plays"])
            }
            summary.contexts = try Row.fetchAll(db, sql: """
                SELECT context, MAX(playedAt) AS last FROM play WHERE context IS NOT NULL
                GROUP BY context ORDER BY last DESC LIMIT 16
                """).compactMap { row in
                let key: String? = row["context"]
                guard let key, let context = PlayContext(key: key) else { return nil }
                return RecentContext(context: context, playedAt: row["last"])
            }
            summary.totalPlays = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM play WHERE counted = 1") ?? 0
            return summary
        }
    }
}

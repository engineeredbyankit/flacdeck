import CryptoKit
import Foundation
import os

/// FlacDeck's only analytics: once a day it tells TelemetryDeck (telemetrydeck.com) that it
/// was used, so I can see how many people use FlacDeck. The message has a random ID made on
/// this Mac (hashed before it leaves), the app version and if it's a test build. No song,
/// folder, file or name is sent, and nothing else about the Mac.
///
/// It's a plain request to TelemetryDeck's signal endpoint, in the same format its Swift SDK
/// sends (SDK 2.14.2), without the SDK, because the SDK also adds device details and session
/// stats to every signal.
///
/// Only builds with a TelemetryDeck app ID (TELEMETRYDECK_APP_ID in Config/Local.xcconfig)
/// send anything, and the switch in Settings → General turns it off. Debug builds send test
/// signals, which TelemetryDeck keeps apart from the real count.
enum UsageCount {
    private static let lastSentKey = "usageCountLastSentDay"
    private static let installIDKey = "usageCountID"
    private static let endpoint = URL(string: "https://nom.telemetrydeck.com/v2/")!
    private static var timer: Timer?
    private static var sending = false

    /// This build's TelemetryDeck app ID, or nil when it has none.
    static let appID: String? = {
        let value = (Bundle.main.object(forInfoDictionaryKey: "TelemetryDeckAppID") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty || value.contains("$(") ? nil : value
    }()

    static var isAvailable: Bool { appID != nil }

    /// Checks at launch, then every hour, so a FlacDeck that stays open for days still counts
    /// once on each of them, and a day without internet is sent later.
    static func start() {
        guard isAvailable, timer == nil, !AppPaths.usesTestData else { return }
        sendIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { _ in
            MainActor.assumeIsolated {
                sendIfDue()
            }
        }
    }

    /// Sends today's signal, unless it already went today or the switch is off.
    static func sendIfDue() {
        guard let appID, AppSettings.shared.shareUsageCount, !sending else { return }
        let today = day(Date())
        guard AppDefaults.store.string(forKey: lastSentKey) != today else { return }

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let signal = Signal(
            receivedAt: timestamp(Date()),
            appID: appID,
            clientUser: hashedInstallID(),
            sessionID: UUID().uuidString,
            type: "FlacDeck.usedToday",
            payload: ["TelemetryDeck.AppInfo.version": version],
            isTestMode: isTestBuild ? "true" : "false"
        )
        guard let body = try? JSONEncoder().encode([signal]) else { return }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        sending = true
        Task {
            defer { sending = false }
            let status: Int
            let answer: String
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                status = (response as? HTTPURLResponse)?.statusCode ?? 0
                answer = String(decoding: data.prefix(300), as: UTF8.self)
            } catch {
                // Offline or similar: the next hourly check tries again.
                DebugLog.log("Usage count: not sent, \(error.localizedDescription)")
                return
            }
            DebugLog.log("Usage count: TelemetryDeck answered \(status) \(answer)")
            AppLog.app.notice("Usage count: TelemetryDeck answered \(status)")
            // Sent, or refused for good (4xx): done for today. A server error tries again.
            if (200..<500).contains(status) {
                AppDefaults.store.set(today, forKey: lastSentKey)
            }
        }
    }

    private static var isTestBuild: Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }

    /// SHA-256 of a random ID made once for this Mac's FlacDeck. TelemetryDeck hashes it again
    /// on its side, so the ID itself never leaves the Mac.
    private static func hashedInstallID() -> String {
        let defaults = AppDefaults.store
        let id: String
        if let saved = defaults.string(forKey: installIDKey) {
            id = saved
        } else {
            id = UUID().uuidString
            defaults.set(id, forKey: installIDKey)
        }
        return SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// "2026-11-28", on the Mac's own calendar.
    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// The SDK's date format: "2026-11-28T08:40:00+0000", in UTC.
    private static func timestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }

    /// One signal, with the fields TelemetryDeck's SDK sends.
    private nonisolated struct Signal: Encodable, Sendable {
        let receivedAt: String
        let appID: String
        let clientUser: String
        let sessionID: String
        let type: String
        let payload: [String: String]
        let isTestMode: String
    }
}

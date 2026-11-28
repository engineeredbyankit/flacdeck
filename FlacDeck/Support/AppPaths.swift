import Foundation

/// Where FlacDeck keeps its own files: ~/Library/Application Support/FlacDeck.
nonisolated enum AppPaths {
    static let supportFolder: URL = {
        let files = FileManager.default
        let base = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appending(path: "FlacDeck", directoryHint: .isDirectory)
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static let artworkFolder: URL = {
        let folder = supportFolder.appending(path: "Artwork", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static var databaseURL: URL { supportFolder.appending(path: "Library.sqlite") }
    static var playerStateURL: URL { supportFolder.appending(path: "PlayerState.json") }

    /// A file or folder path without a trailing slash, so paths compare cleanly.
    static func normalized(_ url: URL) -> String {
        var path = url.standardizedFileURL.path(percentEncoded: false)
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }
}

nonisolated enum Format {
    /// 75.4 → "1:15", 3725 → "1:02:05"
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// 44100 → "44.1 kHz", 96000 → "96 kHz"
    static func sampleRate(_ hertz: Double) -> String {
        guard hertz > 0 else { return "–" }
        let kilo = hertz / 1000
        if kilo == kilo.rounded() {
            return "\(Int(kilo)) kHz"
        }
        return String(format: "%.1f kHz", kilo)
    }

    /// 44100 → "44.1", 96000 → "96"
    static func shortRate(_ hertz: Int) -> String {
        let kilo = Double(hertz) / 1000
        if kilo == kilo.rounded() {
            return "\(Int(kilo))"
        }
        return String(format: "%.1f", kilo)
    }
}

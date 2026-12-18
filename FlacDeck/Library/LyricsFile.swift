import AppKit
import UniformTypeIdentifiers

/// A text file someone else made, in whatever encoding: UTF-8 mostly, but lyrics and presets
/// from the internet can also be UTF-16 or an old Windows one.
nonisolated enum TextFile {
    /// Nil when it can't be read, isn't text, or is far too big to be lyrics or a preset.
    static func read(_ url: URL) -> String? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 5_000_000,
              let data = try? Data(contentsOf: url) else { return nil }
        return text(data)
    }

    static func text(_ data: Data) -> String? {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        // Text has no zero bytes; a picture or a song does.
        guard !data.contains(0) else { return nil }
        if let text = String(data: data, encoding: .utf8) { return text }
        var converted: NSString?
        guard NSString.stringEncoding(for: data, convertedString: &converted, usedLossyConversion: nil) != 0 else { return nil }
        return converted as String?
    }
}

extension AppModel {
    static let lyricsFileTypes: [UTType] = [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]

    /// Import Lyrics File…, for one song. The lyrics are saved in FlacDeck's library and win
    /// over any others; the song and the lyrics file stay as they are.
    func importLyrics(for track: Track) {
        let panel = NSOpenPanel()
        panel.title = "Import Lyrics"
        panel.message = "Pick an .lrc or .txt file with the lyrics for “\(track.title)”."
        panel.prompt = "Import"
        panel.allowedContentTypes = Self.lyricsFileTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importLyrics(from: url, for: track)
    }

    func importLyrics(from url: URL, for track: Track) {
        guard let text = TextFile.read(url) else {
            ui.importReport = ImportReport(title: "Lyrics Not Imported", message: "“\(url.lastPathComponent)” can't be read as text.")
            return
        }
        guard let saved = lyrics.save(text: text, for: track) else {
            ui.importReport = ImportReport(title: "Lyrics Not Imported", message: "“\(url.lastPathComponent)” has no lyrics in it.")
            return
        }
        DebugLog.log("Import \(url.lastPathComponent): \(saved.synced ? "synced" : "plain"), \(saved.lines.count) lines for \(track.title)")
        // The playing song shows its new lyrics right away. For another one, say it worked.
        guard lyrics.trackPath != track.path else { return }
        let lines = saved.lines.count == 1 ? "1 line" : "\(saved.lines.count.formatted()) lines"
        ui.importReport = ImportReport(title: "Lyrics Imported", message: "“\(track.title)” has \(saved.synced ? "synced lyrics" : "lyrics") now, \(lines).")
    }
}

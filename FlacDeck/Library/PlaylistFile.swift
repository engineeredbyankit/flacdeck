import AppKit
import Foundation
import UniformTypeIdentifiers

/// Playlists as M3U8 files, the kind most players read and write: a text file with one song's
/// path per line, and an #EXTINF line with its length and name before each.
nonisolated enum PlaylistFile {
    static let extensions = ["m3u8", "m3u"]

    /// The songs in the file, as paths, in order. Paths can be whole (/Users/…), relative to
    /// the playlist's own folder, or file:// links. Anything else (a web stream) is kept as it
    /// is, so it counts as a song that isn't in the library.
    static func paths(in data: Data, folder: URL) -> [String] {
        // M3U8 is UTF-8. An old .m3u can be in Windows' Latin letters, where any bytes are valid.
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
        var paths: [String] = []
        for line in text.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            // A byte order mark at the very start is not part of the first line.
            let line = line.hasPrefix("\u{FEFF}") ? line.dropFirst() : line
            guard !line.hasPrefix("#"), line.contains(where: { !$0.isWhitespace }) else { continue }
            paths.append(path(of: String(line), folder: folder))
        }
        return paths
    }

    private static func path(of entry: String, folder: URL) -> String {
        if entry.lowercased().hasPrefix("file:"), let url = URL(string: entry.trimmingCharacters(in: .whitespaces)), url.isFileURL {
            return AppPaths.normalized(url)
        }
        if entry.contains("://") {
            return entry
        }
        if entry.hasPrefix("/") {
            return AppPaths.normalized(URL(fileURLWithPath: entry))
        }
        return AppPaths.normalized(folder.appending(path: entry))
    }

    /// The file for a playlist: whole paths, in order. `track` finds a song in the library;
    /// one that isn't there right now still goes in, with its path alone. A song of a CUE sheet
    /// goes in with FlacDeck's own path (CueFiles.songPath): importing it here needs that, and an
    /// M3U8 has no way to tell other players about a part of a file.
    static func text(paths: [String], track: (String) -> Track?) -> String {
        var lines = ["#EXTM3U"]
        for path in paths {
            if let track = track(path) {
                let name = "\(track.displayArtist) - \(track.title)".split(whereSeparator: \.isNewline).joined(separator: " ")
                lines.append("#EXTINF:\(Int(track.duration.rounded())),\(name)")
            } else {
                lines.append("#EXTINF:-1,\(((path as NSString).lastPathComponent as NSString).deletingPathExtension)")
            }
            // A name with a line break in it would be cut in two, so that one goes as a link.
            // Accents go in as one character (é), the way files are usually named and other
            // players write them; macOS hands FlacDeck some as two (e and ´).
            lines.append(path.contains(where: \.isNewline) ? URL(fileURLWithPath: path).absoluteString : path.precomposedStringWithCanonicalMapping)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// How an import or export went, for the message after it.
struct ImportReport {
    let title: String
    let message: String
}

extension AppModel {
    /// File → Import Playlist…
    func importPlaylists() {
        let panel = NSOpenPanel()
        panel.title = "Import Playlist"
        panel.message = "Pick M3U8 or M3U playlists. Their songs have to be in your music folders."
        panel.prompt = "Import"
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = PlaylistFile.extensions.compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        importPlaylists(from: panel.urls)
    }

    /// Makes a playlist from each file, named after it, with the songs that are in the library,
    /// in the file's order. The others are skipped, and the message says how many.
    func importPlaylists(from urls: [URL]) {
        var lines: [String] = []
        var opened: Int64?
        for url in urls {
            let name = url.deletingPathExtension().lastPathComponent
            let data: Data
            do {
                data = try Data(contentsOf: url)
            } catch {
                lines.append("“\(url.lastPathComponent)” can't be read: \(error.localizedDescription)")
                continue
            }
            let listed = PlaylistFile.paths(in: data, folder: url.deletingLastPathComponent())
            // The library's own spelling of the path: accents can be written two ways.
            let found = listed.compactMap { library.track(path: $0)?.path }
            let skipped = listed.filter { library.track(path: $0) == nil }
            DebugLog.log("Import \(url.lastPathComponent): \(listed.count) songs listed, \(found.count) in the library, \(skipped.count) skipped")
            guard !found.isEmpty else {
                lines.append(listed.isEmpty ? "“\(name)” has no songs in it."
                    : (listed.count == 1 ? "The song in “\(name)” isn't in your library, so no playlist was made."
                        : "None of the \(listed.count.formatted()) songs in “\(name)” are in your library, so no playlist was made."))
                continue
            }
            guard let id = playlists.create(named: name, paths: found) else {
                lines.append("“\(name)” couldn't be saved.")
                continue
            }
            opened = id
            let saved = playlists.playlist(id: id)?.name ?? name
            var line = "“\(saved)”: \(Self.songs(found.count)) imported."
            if !skipped.isEmpty {
                line += " \(Self.songs(skipped.count)) skipped, not in your library: "
                let names = skipped.prefix(5).map { "“\(($0 as NSString).lastPathComponent)”" }
                line += names.joined(separator: ", ") + (skipped.count > 5 ? " and \((skipped.count - 5).formatted()) more." : ".")
            }
            lines.append(line)
        }
        if let opened {
            ui.sidebar = .playlist(opened)
        }
        guard !lines.isEmpty else { return }
        ui.importReport = ImportReport(title: opened == nil ? "Nothing Imported" : (urls.count == 1 ? "Playlist Imported" : "Playlists Imported"),
                                           message: lines.joined(separator: "\n\n"))
    }

    /// Export… on a playlist.
    func exportPlaylist(_ id: Int64) {
        guard let playlist = playlists.playlist(id: id) else { return }
        let panel = NSSavePanel()
        panel.title = "Export Playlist"
        panel.prompt = "Export"
        // A slash or a colon can't be in a file's name.
        panel.nameFieldStringValue = playlist.name.map { "/:".contains($0) ? "-" : String($0) }.joined() + ".m3u8"
        if let type = UTType(filenameExtension: "m3u8") {
            panel.allowedContentTypes = [type]
        }
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try exportPlaylist(id, to: url)
        } catch {
            ui.importReport = ImportReport(title: "Couldn't Export “\(playlist.name)”", message: error.localizedDescription)
        }
    }

    /// Writes the file. Other players can't open songs from CUE sheets, so a message says how
    /// many there are.
    func exportPlaylist(_ id: Int64, to url: URL) throws {
        let paths = playlists.paths(in: id)
        try Data(PlaylistFile.text(paths: paths, track: library.track(path:)).utf8).write(to: url, options: .atomic)
        let parts = paths.filter { CueFiles.filePath($0) != $0 }.count
        DebugLog.log("Exported \(paths.count) songs to \(url.lastPathComponent), \(parts) from CUE sheets")
        guard parts > 0 else { return }
        let name = playlists.playlist(id: id)?.name ?? url.deletingPathExtension().lastPathComponent
        ui.importReport = ImportReport(title: "Playlist Exported", message: "\(Self.songs(parts)) in “\(name)” can only be opened by FlacDeck. "
            + (parts == 1 ? "It comes" : "They come") + " from a CUE sheet, and a playlist file can't point other players to a part of a longer file.")
    }

    private static func songs(_ count: Int) -> String {
        count == 1 ? "1 song" : "\(count.formatted()) songs"
    }
}

import Foundation

/// A CUE sheet: the list of songs inside one long audio file (a whole album ripped to a single
/// FLAC), with where each starts. It's a text file next to the audio, or a CUESHEET tag in it.
nonisolated struct CueSheet: Sendable, Equatable {
    struct Song: Sendable, Equatable {
        var number: Int
        var title = ""
        var performer = ""
        var isrc = ""
        /// Where it starts (its INDEX 01), in seconds. Nil until the sheet says.
        var start: Double?
        /// The audio file it's in, as the sheet names it.
        var file = ""
        var trackGain: String?
        var trackPeak: String?
    }

    var title = ""
    var performer = ""
    var genre = ""
    var date = ""
    var disc: Int?
    var discTotal: Int?
    var albumGain: String?
    var albumPeak: String?
    var songs: [Song] = []

    static func parse(_ data: Data) -> CueSheet {
        // Most are UTF-8 or in Windows' Latin letters, where any bytes are valid.
        parse(String(data: data, encoding: .utf8) ?? (data.starts(with: [0xFF, 0xFE]) ? String(data: data, encoding: .utf16) : nil)
            ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self))
    }

    static func parse(_ text: String) -> CueSheet {
        var sheet = CueSheet()
        var file = ""
        var song: Song?
        var isAudio = true
        func finish() {
            if let song, isAudio, song.start != nil { sheet.songs.append(song) }
            song = nil
        }
        for line in text.split(whereSeparator: \.isNewline) {
            let words = words(in: line)
            guard let command = words.first?.uppercased(), words.count > 1 else { continue }
            let value = words[1]
            switch command {
            case "FILE":
                file = value
            case "TRACK":
                finish()
                isAudio = words.count < 3 || words[2].uppercased() == "AUDIO"
                song = Song(number: Int(value) ?? sheet.songs.count + 1)
            case "TITLE":
                if song != nil { song?.title = value } else { sheet.title = value }
            case "PERFORMER":
                if song != nil { song?.performer = value } else { sheet.performer = value }
            case "ISRC":
                song?.isrc = value
            case "INDEX":
                // INDEX 01 is where the song starts; INDEX 00 is the gap before it, which plays
                // at the end of the song before. The file is the one named last: some rippers
                // put a FILE line between a song's two indexes.
                if Int(value) == 1, words.count > 2, let start = seconds(words[2]) {
                    song?.start = start
                    song?.file = file
                }
            case "REM" where words.count > 2:
                let text = words[2...].joined(separator: " ")
                switch value.uppercased() {
                case "GENRE": sheet.genre = text
                case "DATE": sheet.date = text
                case "DISCNUMBER": sheet.disc = Int(text)
                case "TOTALDISCS", "DISCTOTAL": sheet.discTotal = Int(text)
                case "REPLAYGAIN_ALBUM_GAIN": sheet.albumGain = text
                case "REPLAYGAIN_ALBUM_PEAK": sheet.albumPeak = text
                case "REPLAYGAIN_TRACK_GAIN": song?.trackGain = text
                case "REPLAYGAIN_TRACK_PEAK": song?.trackPeak = text
                default: break
                }
            default:
                break
            }
        }
        finish()
        return sheet
    }

    /// The words of a line; one in quotes can have spaces.
    private static func words(in line: Substring) -> [String] {
        var words: [String] = []
        var current = ""
        var quoted = false
        var started = false
        for character in line {
            if character == "\"" {
                quoted.toggle()
                started = true
            } else if character.isWhitespace || character == "\u{FEFF}", !quoted {
                if started { words.append(current) }
                current = ""
                started = false
            } else {
                current.append(character)
                started = true
            }
        }
        if started { words.append(current) }
        return words
    }

    /// "04:32:17" (minutes, seconds, 1/75 seconds) → seconds.
    private static func seconds(_ text: String) -> Double? {
        let parts = text.split(separator: ":").map { Int($0) }
        guard parts.count == 3, let minutes = parts[0], let seconds = parts[1], let frames = parts[2] else { return nil }
        return Double((minutes * 60 + seconds) * 75 + frames) / 75
    }

    /// The sheet with only the songs in the file called `name`, in order. A sheet often names
    /// the WAV that was there before the FLAC was made, so the ending doesn't have to match.
    func songs(inFileNamed name: String) -> [Song] {
        func stem(_ name: String) -> String {
            let last = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? name
            return (last as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping.lowercased()
        }
        let wanted = stem(name)
        return songs.filter { stem($0.file) == wanted }.sorted { ($0.start ?? 0) < ($1.start ?? 0) }
    }

    /// The only file every song is in, when there's just one.
    var singleFile: String? {
        guard let first = songs.first?.file, songs.allSatisfy({ $0.file == first }) else { return nil }
        return first
    }
}

/// Finds the sheet for an audio file, and turns it into songs.
nonisolated enum CueFiles {
    /// A sheet next to an audio file.
    struct Sidecar: Sendable, Equatable {
        let path: String
        let modifiedAt: Double
    }

    /// Marks a song of a sheet in its path: "Album.flac#cue03". The part before it is the file.
    static let marker = "#cue"

    static func songPath(_ file: String, _ number: Int) -> String {
        file + marker + String(format: "%02d", number)
    }

    /// The audio file of a song's path.
    static func filePath(_ path: String) -> String {
        guard let range = path.range(of: marker, options: .backwards),
              !path[range.upperBound...].isEmpty, path[range.upperBound...].allSatisfy(\.isNumber) else { return path }
        return String(path[..<range.lowerBound])
    }

    /// Gives each audio file the sheet next to it that lists two or more songs in it. (A sheet
    /// for an album that's already one file per song has nothing to add.)
    static func match(_ files: inout [LibraryScanner.FileInfo], with sheets: [URL]) {
        guard !sheets.isEmpty else { return }
        let byFolder = Dictionary(grouping: files.indices) { files[$0].url.deletingLastPathComponent().path(percentEncoded: false) }
        for url in sheets.sorted(by: { $0.path(percentEncoded: false) < $1.path(percentEncoded: false) }) {
            guard let inFolder = byFolder[url.deletingLastPathComponent().path(percentEncoded: false)],
                  let data = try? Data(contentsOf: url), data.count < 4_000_000 else { continue }
            let sheet = CueSheet.parse(data)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let sidecar = Sidecar(path: AppPaths.normalized(url), modifiedAt: modified?.timeIntervalSince1970 ?? 0)
            for index in inFolder where files[index].cue == nil {
                if songs(of: sheet, in: files[index].url, sheetURL: url).count > 1 {
                    files[index].cue = sidecar
                }
            }
        }
    }

    /// The songs `sheet` has in `file`: by the name in the sheet, or by the sheet's own name
    /// when the audio was renamed along with it.
    static func songs(of sheet: CueSheet, in file: URL, sheetURL: URL?) -> [CueSheet.Song] {
        let named = sheet.songs(inFileNamed: file.lastPathComponent)
        if !named.isEmpty { return named }
        guard let single = sheet.singleFile else { return [] }
        let stem = file.deletingPathExtension().lastPathComponent.lowercased()
        let sheetStem = sheetURL?.deletingPathExtension().lastPathComponent.lowercased()
        // "Album.cue" or "Album.flac.cue" next to "Album.flac".
        guard sheetURL == nil || sheetStem == stem || sheetStem == file.lastPathComponent.lowercased() else { return [] }
        return sheet.songs(inFileNamed: single)
    }

    /// The sheet of a file: the one next to it, or the one in its CUESHEET tag (`path` is then
    /// the audio file itself).
    static func sheet(at path: String) -> CueSheet? {
        let url = URL(fileURLWithPath: path)
        if url.pathExtension.lowercased() == "cue" {
            return (try? Data(contentsOf: url)).map { CueSheet.parse($0) }
        }
        return CustomTags.read(from: url).first { $0.key.uppercased() == "CUESHEET" }.map { CueSheet.parse($0.value) }
    }

    /// The sheets in the folder of `file`, for a file opened on its own.
    static func sheets(nextTo file: URL) -> [URL] {
        let inside = try? FileManager.default.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil,
                                                                 options: .skipsHiddenFiles)
        return (inside ?? []).filter { $0.pathExtension.lowercased() == "cue" }
    }

    /// The songs of `whole`, a file read as one track. Empty when there's no sheet for it, or
    /// the sheet doesn't fit the file.
    static func split(_ whole: Track, sidecar: Sidecar?, known: [String: LibraryDatabase.FileStamp]) -> [Track] {
        let source = sidecar?.path ?? whole.path
        guard sidecar != nil || ["flac", "mp3", "m4a", "ape", "wv"].contains(whole.url.pathExtension.lowercased()),
              let sheet = sheet(at: source) else { return [] }
        let songs = songs(of: sheet, in: whole.url, sheetURL: sidecar.map { URL(fileURLWithPath: $0.path) })
            .filter { ($0.start ?? 0) < whole.duration - 0.1 || whole.duration <= 0 }
        guard songs.count > 1 else { return [] }
        return songs.enumerated().map { index, song in
            let end = index + 1 < songs.count ? songs[index + 1].start : nil
            let start = song.start ?? 0
            var track = whole
            track.path = songPath(whole.path, song.number)
            track.rowID = known[track.path]?.id
            track.addedAt = known[track.path]?.addedAt ?? whole.addedAt
            track.title = song.title.isEmpty ? "Track \(song.number)" : song.title
            track.artist = [song.performer, sheet.performer, whole.artist].first { !$0.isEmpty } ?? ""
            track.album = sheet.title.isEmpty ? whole.album : sheet.title
            track.albumArtist = sheet.performer.isEmpty ? whole.albumArtist : sheet.performer
            track.genre = sheet.genre.isEmpty ? whole.genre : sheet.genre
            track.year = TrackTags.year(from: sheet.date) ?? whole.year
            track.trackNumber = song.number
            track.trackTotal = songs.count
            track.discNumber = sheet.disc ?? whole.discNumber
            track.discTotal = sheet.discTotal ?? whole.discTotal
            track.duration = max((end ?? whole.duration) - start, 0)
            // Lyrics in the file, if any, are the whole album's.
            track.hasEmbeddedLyrics = false
            track.cueStart = start
            track.cueEnd = end
            track.cueFile = source
            return track
        }
    }
}

/// The part of a file that is one song, for the player.
nonisolated struct CuePart: Sendable, Equatable {
    let number: Int
    let start: Double
    /// Nil: to the end of the file.
    let end: Double?
    /// The sheet it comes from (the audio file itself when the sheet is in its tags).
    let sheet: String

    /// The song's gain from its sheet. The file's own tags only have one for the whole album.
    func replayGain(fileTags: [CustomTags.Tag]) -> ReplayGain {
        var gain = ReplayGain(tags: fileTags)
        gain.albumGain = gain.albumGain ?? gain.trackGain
        gain.albumPeak = gain.albumPeak ?? gain.trackPeak
        gain.trackGain = nil
        gain.trackPeak = nil
        guard let sheet = CueFiles.sheet(at: sheet) else { return gain }
        let song = sheet.songs.first { $0.number == number }
        var tags: [CustomTags.Tag] = []
        if let text = song?.trackGain { tags.append(("REPLAYGAIN_TRACK_GAIN", text)) }
        if let text = song?.trackPeak { tags.append(("REPLAYGAIN_TRACK_PEAK", text)) }
        if let text = sheet.albumGain { tags.append(("REPLAYGAIN_ALBUM_GAIN", text)) }
        if let text = sheet.albumPeak { tags.append(("REPLAYGAIN_ALBUM_PEAK", text)) }
        // foobar2000 keeps them in the file's tags, one set per song.
        let prefix = String(format: "CUE_TRACK%02d_", number)
        for tag in fileTags where tag.key.uppercased().hasPrefix(prefix) {
            tags.append((String(tag.key.dropFirst(prefix.count)), tag.value))
        }
        let own = ReplayGain(tags: tags)
        return ReplayGain(trackGain: own.trackGain, trackPeak: own.trackPeak,
                          albumGain: own.albumGain ?? gain.albumGain, albumPeak: own.albumPeak ?? gain.albumPeak)
    }
}

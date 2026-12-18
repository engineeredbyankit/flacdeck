import Foundation

nonisolated struct LyricLine: Codable, Sendable, Identifiable, Hashable {
    var id: Int
    /// Seconds into the song; nil for lyrics without timing.
    var time: Double?
    var text: String
}

nonisolated struct Lyrics: Codable, Sendable, Equatable {
    var lines: [LyricLine]
    /// Every line has a time, so the playing line can be followed.
    var synced: Bool
    /// Where they came from, shown under the lyrics.
    var source: String
    var instrumental = false

    /// The line playing at `time` (synced lyrics only).
    func index(at time: Double) -> Int? {
        guard synced, !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var found: Int?
        while low <= high {
            let middle = (low + high) / 2
            if (lines[middle].time ?? 0) <= time {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return found
    }
}

/// Reads LRC ("[01:23.45]words") and plain text.
nonisolated enum LRCParser {
    static func parse(_ text: String, source: String) -> Lyrics? {
        var timed: [(time: Double, text: String)] = []
        var plain: [String] = []
        var offset = 0.0
        for raw in text.components(separatedBy: .newlines) {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces))
            var stamps: [Double] = []
            var hadTag = false
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let seconds = timestamp(tag) {
                    stamps.append(seconds)
                } else {
                    hadTag = true
                    let lower = tag.lowercased()
                    if lower.hasPrefix("offset:"),
                       let milliseconds = Double(lower.dropFirst("offset:".count).trimmingCharacters(in: .whitespaces)) {
                        offset = milliseconds / 1000
                    }
                }
                rest = rest[rest.index(after: close)...]
            }
            let words = clean(rest.trimmingCharacters(in: .whitespaces))
            if !stamps.isEmpty {
                for stamp in stamps {
                    timed.append((stamp, words))
                }
            } else if !hadTag {
                plain.append(words)
            }
        }
        if timed.count >= 3 {
            let lines = timed.sorted { $0.time < $1.time }.enumerated().map { index, line in
                LyricLine(id: index, time: max(0, line.time - offset), text: line.text)
            }
            return Lyrics(lines: lines, synced: true, source: source)
        }
        while plain.first?.isEmpty == true { plain.removeFirst() }
        while plain.last?.isEmpty == true { plain.removeLast() }
        guard plain.contains(where: { !$0.isEmpty }) else { return nil }
        let lines = plain.enumerated().map { LyricLine(id: $0.offset, time: nil, text: $0.element) }
        return Lyrics(lines: lines, synced: false, source: source)
    }

    /// Strips the word timings ("<00:52.85>On <00:53.10>a …") and singer marks ("v1:", "bg:")
    /// that karaoke-style lyrics carry, leaving the words.
    static func clean(_ text: String) -> String {
        guard text.contains("<") || text.contains(":") else { return text }
        var cleaned = text.replacingOccurrences(of: #"<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>"#, with: "", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"^\s*(?:v\d{1,4}|bg)\s*:\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        cleaned = cleaned.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return cleaned.trimmingCharacters(in: .whitespaces)
    }

    /// "01:23.45", "1:23", "01:23:45" → seconds.
    static func timestamp(_ tag: Substring) -> Double? {
        let parts = tag.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, let minutes = Int(parts[0].trimmingCharacters(in: .whitespaces)) else { return nil }
        let seconds = parts[1].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ":", with: ".")
        guard let value = Double(seconds), value >= 0 else { return nil }
        return Double(minutes) * 60 + value
    }
}

/// Lyrics saved in Application Support/FlacDeck/Lyrics, one file per song.
nonisolated enum LyricsCache {
    nonisolated struct Entry: Codable, Sendable {
        var lyrics: Lyrics?
        /// When lrclib.net last had nothing, so it isn't asked again for a week.
        var missedOnlineAt: Double?
    }

    static let folder: URL = {
        let folder = AppPaths.supportFolder.appending(path: "Lyrics", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static func url(for path: String) -> URL {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in path.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return folder.appending(path: String(hash, radix: 16) + ".json")
    }

    static func read(_ path: String) -> Entry? {
        guard let data = try? Data(contentsOf: url(for: path)) else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }

    static func write(_ entry: Entry, for path: String) {
        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: url(for: path), options: .atomic)
    }

    static func remove(_ path: String) {
        try? FileManager.default.removeItem(at: url(for: path))
    }

    /// Deletes every saved lyrics file. Returns how many there were.
    @discardableResult
    static func removeAll() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var removed = 0
        for file in files where file.pathExtension == "json" {
            if (try? FileManager.default.removeItem(at: file)) != nil {
                removed += 1
            }
        }
        return removed
    }
}

/// Where lyrics come from, in order: saved ones, an .lrc file next to the song, the song's
/// own tags, then lrclib.net.
nonisolated enum LyricsSource {
    static func find(for track: Track, online: Bool, force: Bool) async -> Lyrics? {
        let cached = LyricsCache.read(track.path)
        if let lyrics = cached?.lyrics {
            return lyrics
        }
        if let local = sidecar(for: track) {
            return local
        }
        if let embedded = await embedded(for: track) {
            return embedded
        }
        guard online else { return nil }
        if !force, let missed = cached?.missedOnlineAt, Date().timeIntervalSince1970 - missed < 7 * 86_400 {
            return nil
        }
        switch await LRCLib.lyrics(for: track) {
        case .found(let lyrics):
            LyricsCache.write(LyricsCache.Entry(lyrics: lyrics, missedOnlineAt: nil), for: track.path)
            return lyrics
        case .notFound:
            LyricsCache.write(LyricsCache.Entry(lyrics: nil, missedOnlineAt: Date().timeIntervalSince1970), for: track.path)
            return nil
        case .failed:
            return nil
        }
    }

    /// "Song.lrc" (or "Song.txt") in the same folder as "Song.flac".
    static func sidecar(for track: Track) -> Lyrics? {
        // Next to an album in one file it would be the whole album's.
        guard track.cueStart == nil else { return nil }
        let base = track.url.deletingPathExtension()
        for ext in ["lrc", "LRC", "txt"] {
            let url = base.appendingPathExtension(ext)
            if let text = try? String(contentsOf: url, encoding: .utf8), let lyrics = LRCParser.parse(text, source: "\(ext.lowercased()) file next to the song") {
                return lyrics
            }
        }
        return nil
    }

    static func embedded(for track: Track) async -> Lyrics? {
        guard track.hasEmbeddedLyrics else { return nil }
        let text: String?
        if track.codec == "FLAC" {
            text = (try? FLACMetadata.read(from: track.url, includePictures: false))?.lyrics
        } else if ExtraFormats.contains(track.url) {
            text = ExtraTags.read(from: track.url, includePictures: false)?.lyrics
        } else {
            text = await AVTagReader.lyrics(url: track.url)
        }
        guard let text else { return nil }
        return LRCParser.parse(text, source: "Saved in the song file")
    }
}

/// lrclib.net: a free, open lyrics database with synced lyrics. No account or key.
nonisolated enum LRCLib {
    /// lrclib.net asks apps to say who they are: "FlacDeck/1.0 (repo link)".
    static let userAgent: String = {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return "FlacDeck/\(version) (https://github.com/engineeredbyankit/flacdeck)"
    }()

    enum Result: Sendable {
        case found(Lyrics)
        case notFound
        case failed
    }

    nonisolated struct Record: Decodable, Sendable {
        var trackName: String?
        var artistName: String?
        var albumName: String?
        var duration: Double?
        var instrumental: Bool?
        var plainLyrics: String?
        var syncedLyrics: String?
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 12
        configuration.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: configuration)
    }()

    static func lyrics(for track: Track) async -> Result {
        let titles = titleVariants(track.title)
        let artist = mainArtist(track.displayArtist)
        var hadFailure = false
        // Every record seen, for the wider pass at the end.
        var seen: [Record] = []

        // 1. An exact match (title, artist, album, length within 2 seconds).
        if !track.album.isEmpty, artist != "Unknown Artist" {
            for title in titles.prefix(2) {
                switch await get(title: title, artist: artist, album: track.album, duration: track.duration) {
                case .found(let lyrics): return .found(lyrics)
                case .failed: hadFailure = true
                case .notFound: break
                }
            }
        }
        // 2. A search by title and artist, then by title alone, picking the closest length.
        for title in titles.prefix(2) {
            for artistName in [artist, nil] as [String?] {
                guard let records = await search(title: title, artist: artistName == "Unknown Artist" ? nil : artistName) else {
                    hadFailure = true
                    continue
                }
                seen += records
                if let best = pick(records, duration: track.duration, artist: artistName == nil ? artist : nil),
                   let lyrics = convert(best) {
                    return .found(lyrics)
                }
            }
        }

        // 3. Wider: free-text searches (title and singer, title alone, the album), matched on a
        // spelling-insensitive title ("Baahon" = "Bahon"), any of the credited artists, and length.
        let cleanTitle = titles.last ?? track.title
        var queries = ["\(cleanTitle) \(artist)", cleanTitle]
        // The film or album alone finds songs whose titles are spelled differently there.
        for place in [movieName(in: track.title), cleanAlbum(track.album)].compactMap({ $0 }) {
            let key = skeleton(place)
            guard !key.isEmpty, key != skeleton(cleanTitle), !isCompilation(place),
                  !queries.contains(where: { skeleton($0) == key }) else { continue }
            queries.append(place)
        }
        // Without its last word: "Tu Cheez Badi Hain" finds "Tu Cheez Badi Hai …".
        let words = cleanTitle.split(separator: " ")
        if words.count >= 4 {
            queries.append(words.dropLast().joined(separator: " "))
        }
        for query in queries {
            if let lyrics = bestMatch(seen, track: track) {
                return .found(lyrics)
            }
            guard let records = await search(query: query) else {
                hadFailure = true
                continue
            }
            seen += records
        }
        if let lyrics = bestMatch(seen, track: track) {
            return .found(lyrics)
        }
        return hadFailure ? .failed : .notFound
    }

    /// The best record for the song among `records`, or nil. In order of trust:
    /// title, artist and length (within 3 s) agree; title and length (within 2 s) agree but the
    /// credits differ; title and artist agree but it's another edit (within 15 s), which gives
    /// the words only, without times, since they wouldn't line up.
    static func bestMatch(_ records: [Record], track: Track) -> Lyrics? {
        let wantedTitles = Set(titleVariants(track.title).map(skeleton)).subtracting([""])
        let wantedArtists = artistNames(track.displayArtist).map(skeleton).filter { !$0.isEmpty }
        let wantedAlbums = Set([movieName(in: track.title), cleanAlbum(track.album)].compactMap { $0 }.map(skeleton)).subtracting([""])
        var best: (score: Double, lyrics: Lyrics)?
        for record in records {
            guard let name = record.trackName else { continue }
            let titles = titleVariants(name).map(skeleton)
            let sameTitle = !wantedTitles.isDisjoint(with: titles)
            // One title starts with the other: "Na Jane Kahan Se" and "Na Jaane Kahan Se Aayi Hai".
            let longerTitle = !sameTitle && wantedTitles.contains { want in
                titles.contains { have in
                    let (short, long) = want.count <= have.count ? (want, have) : (have, want)
                    return short.count >= 8 && long.hasPrefix(short)
                }
            }
            guard sameTitle || longerTitle else { continue }
            let artistAgrees = record.artistName.map { artistMatches($0, wanted: wantedArtists) } ?? false
            let albumAgrees = record.albumName.map { wantedAlbums.contains(skeleton(cleanAlbum($0))) } ?? false
            let creditsAgree = artistAgrees || albumAgrees
            let lengthKnown = track.duration > 0 && record.duration != nil
            let gap = lengthKnown ? abs((record.duration ?? 0) - track.duration) : 0
            let tier: Int
            // Singer and film both agree: a shorter or longer edit of the same song, up to 30 s.
            let sameRecording = artistAgrees && albumAgrees && lengthKnown && gap <= 30
            if longerTitle {
                if creditsAgree && lengthKnown && gap <= 3 {
                    tier = 1
                } else if sameRecording {
                    tier = 2
                } else {
                    continue
                }
            } else if creditsAgree && gap <= 3 {
                tier = 0
            } else if lengthKnown && gap <= 2 {
                tier = 1
            } else if (creditsAgree && lengthKnown && gap <= 15) || sameRecording {
                tier = 2
            } else {
                continue
            }
            guard let lyrics = tier == 2 ? wordsOnly(record) : convert(record) else { continue }
            // Looser matches must at least sing a word of the title, so a different song with the
            // same name and length isn't taken.
            if tier > 0 || longerTitle, !lyrics.instrumental, !mentionsTitle(lyrics, title: titleVariants(track.title).last ?? track.title) {
                continue
            }
            let score = Double(tier) * 100 + (lyrics.synced ? 0 : 20) + gap
            if best == nil || score < best!.score {
                best = (score, lyrics)
            }
        }
        return best?.lyrics
    }

    /// Whether a word of the title (three letters or more) is sung in the lyrics. Lyrics in
    /// another script pass, since they can't be compared.
    static func mentionsTitle(_ lyrics: Lyrics, title: String) -> Bool {
        let wanted = Set(words(of: title).filter { $0.count >= 3 })
        guard !wanted.isEmpty else { return true }
        // Lyrics in Devanagari or Urdu script can't be checked against a romanized title.
        var latin = 0
        var other = 0
        for line in lyrics.lines {
            for scalar in line.text.unicodeScalars where CharacterSet.letters.contains(scalar) {
                if scalar.isASCII { latin += 1 } else { other += 1 }
            }
        }
        if other > latin {
            return true
        }
        for line in lyrics.lines where !wanted.isDisjoint(with: words(of: line.text)) {
            return true
        }
        return false
    }

    /// Each word's key, as `skeleton` makes it.
    private static func words(of text: String) -> [String] {
        text.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.map(skeleton)
    }

    /// The lyrics without their times, for a recording of another length.
    private static func wordsOnly(_ record: Record) -> Lyrics? {
        let source = "lrclib.net, not synced (another version)"
        if let plain = record.plainLyrics, !plain.isEmpty, let lyrics = LRCParser.parse(plain, source: source) {
            return lyrics
        }
        if let synced = record.syncedLyrics {
            let stripped = synced.replacingOccurrences(of: #"\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]"#, with: "", options: .regularExpression)
            return LRCParser.parse(stripped, source: source)
        }
        return nil
    }

    /// Letters and digits only, lower case, with the spelling differences of romanized Hindi and
    /// Urdu folded together: "Baahon Mein" and "Bahon Mein", "Deewana" and "Diwana",
    /// "Zindagi" and "Jindagi" all give the same key.
    static func skeleton(_ text: String) -> String {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let words = plain.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        var key = words.map { commonSpellings[$0] ?? $0 }.joined()
        for (from, to) in [("ee", "i"), ("oo", "u"), ("ph", "f"), ("w", "v"), ("z", "j"), ("q", "k")] {
            key = key.replacingOccurrences(of: from, with: to)
        }
        // Doubled letters count once: "pyaar" = "pyar", "dill" = "dil".
        var folded = ""
        for character in key where character != folded.last {
            folded.append(character)
        }
        return folded
    }

    /// Words written several ways in romanized Hindi, in one spelling.
    private static let commonSpellings = [
        "nahin": "nahi", "hain": "hai", "mein": "me", "main": "me", "hoon": "hu", "hun": "hu",
        "kyun": "kyu", "kyon": "kyu", "yun": "yu", "yoon": "yu",
    ]

    /// Every name in "A, B & C feat. D".
    static func artistNames(_ artist: String) -> [String] {
        var names = [artist]
        for separator in [",", "&", " x ", " X ", ";", " / ", " feat. ", " Feat. ", " ft. ", " Ft. ", " featuring ", " and ", " And "] {
            names = names.flatMap { $0.components(separatedBy: separator) }
        }
        return names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "Unknown Artist" }
    }

    private static func artistMatches(_ credited: String, wanted: [String]) -> Bool {
        let names = artistNames(credited).map(skeleton).filter { !$0.isEmpty }
        for name in names {
            for want in wanted {
                if name == want { return true }
                if min(name.count, want.count) >= 5, name.contains(want) || want.contains(name) { return true }
            }
        }
        return false
    }

    private static func get(title: String, artist: String, album: String, duration: Double) async -> Result {
        var components = URLComponents(string: "https://lrclib.net/api/get")
        components?.queryItems = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
            URLQueryItem(name: "album_name", value: album),
            URLQueryItem(name: "duration", value: String(Int(duration.rounded()))),
        ]
        guard let url = components?.url else { return .failed }
        do {
            let (data, response) = try await session.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 404 { return .notFound }
            guard status == 200 else { return .failed }
            let record = try JSONDecoder().decode(Record.self, from: data)
            return convert(record).map(Result.found) ?? .notFound
        } catch {
            return .failed
        }
    }

    private static func search(title: String, artist: String?) async -> [Record]? {
        var items = [URLQueryItem(name: "track_name", value: title)]
        if let artist {
            items.append(URLQueryItem(name: "artist_name", value: artist))
        }
        return await search(items)
    }

    /// lrclib.net's free-text search, over titles, artists and albums.
    static func search(query: String) async -> [Record]? {
        await search([URLQueryItem(name: "q", value: query)])
    }

    private static func search(_ items: [URLQueryItem]) async -> [Record]? {
        var components = URLComponents(string: "https://lrclib.net/api/search")
        components?.queryItems = items
        guard let url = components?.url else { return nil }
        do {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return try JSONDecoder().decode([Record].self, from: data)
        } catch {
            return nil
        }
    }

    /// The record with lyrics whose length is closest (within 3 seconds); synced ones first.
    private static func pick(_ records: [Record], duration: Double, artist: String?) -> Record? {
        let wantedArtist = artist.map(fold)
        let usable = records.filter { record in
            guard (record.syncedLyrics?.isEmpty == false) || (record.plainLyrics?.isEmpty == false) || record.instrumental == true else { return false }
            if duration > 0, let length = record.duration, abs(length - duration) > 3 { return false }
            if let wantedArtist, let name = record.artistName, !fold(name).contains(wantedArtist), !wantedArtist.contains(fold(name)) { return false }
            return true
        }
        return usable.min { first, second in
            let firstSynced = first.syncedLyrics?.isEmpty == false
            let secondSynced = second.syncedLyrics?.isEmpty == false
            if firstSynced != secondSynced { return firstSynced }
            return abs((first.duration ?? duration) - duration) < abs((second.duration ?? duration) - duration)
        }
    }

    private static func convert(_ record: Record) -> Lyrics? {
        if let synced = record.syncedLyrics, let lyrics = LRCParser.parse(synced, source: "lrclib.net") {
            return lyrics
        }
        if let plain = record.plainLyrics, let lyrics = LRCParser.parse(plain, source: "lrclib.net") {
            return lyrics
        }
        if record.instrumental == true {
            return Lyrics(lines: [], synced: false, source: "lrclib.net", instrumental: true)
        }
        return nil
    }

    /// The title as tagged, then without "(From …)", "[Remastered]", "feat. …" and similar.
    static func titleVariants(_ title: String) -> [String] {
        var variants = [title]
        var cleaned = title
        for separator in [" - From ", " | From ", " – From ", " - from "] {
            if let range = cleaned.range(of: separator) {
                cleaned = String(cleaned[..<range.lowerBound])
            }
        }
        cleaned = cleaned.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        // "Song, From ''Movie''", "Song From "Movie"".
        cleaned = cleaned.replacingOccurrences(of: #"[\s,]*[Ff]rom\s+["'“”‘’].*$"#, with: "", options: .regularExpression)
        for marker in [" feat. ", " ft. ", " featuring ", " Feat. ", " Ft. "] {
            if let range = cleaned.range(of: marker) {
                cleaned = String(cleaned[..<range.lowerBound])
            }
        }
        // "Song - Remastered 2011", "Song - Live": the part before " - ".
        if let range = cleaned.range(of: " - ") {
            cleaned = String(cleaned[..<range.lowerBound])
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–\"'")))
        if !cleaned.isEmpty, cleaned != title {
            variants.append(cleaned)
        }
        return variants
    }

    /// "Movie" from a title like "Song - From "Movie"" or "Song (From ''Movie'')".
    static func movieName(in title: String) -> String? {
        guard let range = title.range(of: #"[Ff]rom\s+["'“”‘’]+([^"'“”‘’]+)["'“”‘’]"#, options: .regularExpression) else { return nil }
        let name = title[range]
            .replacingOccurrences(of: #"^[Ff]rom\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\"'“”‘’ "))
        return name.isEmpty ? nil : name
    }

    /// The album without "(Original Motion Picture Soundtrack)", "[Deluxe]" or " - Udit Narayan".
    static func cleanAlbum(_ album: String) -> String {
        var cleaned = album.replacingOccurrences(of: #"\s*[\(\[][^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        if let range = cleaned.range(of: " - ") {
            cleaned = String(cleaned[..<range.lowerBound])
        }
        return cleaned.trimmingCharacters(in: .whitespaces)
    }

    /// Compilations ("Best of …", "Vol. 2") say nothing about which film or album a song is from.
    static func isCompilation(_ album: String) -> Bool {
        let lower = album.lowercased()
        return ["collection", "best of", "greatest", "hits", "vol.", "volume", "legendary", "essential", "top "].contains { lower.contains($0) }
    }

    /// The first artist of "A, B & C feat. D".
    static func mainArtist(_ artist: String) -> String {
        var name = artist
        for separator in [",", " & ", " x ", " X ", ";", " / ", " feat", " Feat", " ft.", " Ft."] {
            if let range = name.range(of: separator) {
                name = String(name[..<range.lowerBound])
            }
        }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? artist : trimmed
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

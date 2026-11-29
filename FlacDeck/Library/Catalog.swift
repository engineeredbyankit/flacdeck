import Foundation

/// Songs with the same album name from the same album artist. When the tags have no album
/// artist, songs in the same folder make the album, so a soundtrack with a different singer
/// on every song stays one album.
nonisolated struct Album: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let artist: String
    let year: Int?
    /// In disc and track order.
    let trackIDs: [Int64]
    let coverTrackID: Int64?
    let duration: Double
    /// "FLAC 24/96" when every song has the same format, nil when they differ.
    let format: String?
}

/// Everyone named in the songs' artist tags. "A, B feat. C" counts for A, B and C.
nonisolated struct Artist: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    /// Album by album, then by disc and track.
    let trackIDs: [Int64]
    let albumIDs: [String]
    let coverTrackID: Int64?
}

nonisolated enum Catalog {
    struct Snapshot: Sendable {
        let version: Int
        let albums: [Album]
        let artists: [Artist]
        let albumsByID: [String: Album]
        let artistsByID: [String: Artist]
    }

    static func build(from tracks: [Track], version: Int) -> Snapshot {
        // A hundred thousand songs share a few thousand album and artist names: each name is
        // folded once, not once per song (or per comparison).
        var folds = FoldCache()
        let albumIDs = tracks.map { albumID(of: $0, folds: &folds) }
        let albums = makeAlbums(from: tracks, albumIDs: albumIDs)
        let artists = makeArtists(from: tracks, albumIDs: albumIDs, albums: albums, folds: &folds)
        return Snapshot(version: version,
                        albums: albums,
                        artists: artists,
                        albumsByID: Dictionary(albums.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
                        artistsByID: Dictionary(artists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespaces)
    }

    /// `fold`, remembered for each text it has seen.
    private struct FoldCache {
        private var folded: [String: String] = [:]

        mutating func fold(_ text: String) -> String {
            if let known = folded[text] {
                return known
            }
            let result = Catalog.fold(text)
            folded[text] = result
            return result
        }
    }

    private static func albumID(of track: Track, folds: inout FoldCache) -> String? {
        let title = folds.fold(track.album)
        guard !title.isEmpty else { return nil }
        let owner = track.albumArtist.isEmpty ? "folder:" + track.folder : folds.fold(track.albumArtist)
        return title + "\u{1F}" + owner
    }

    /// An artist's id from their name.
    static func artistID(_ name: String) -> String {
        fold(name)
    }

    /// The album a song belongs to, or nil when its tags have no album.
    static func albumID(of track: Track) -> String? {
        let title = fold(track.album)
        guard !title.isEmpty else { return nil }
        let owner = track.albumArtist.isEmpty ? "folder:" + track.folder : fold(track.albumArtist)
        return title + "\u{1F}" + owner
    }

    private static func makeAlbums(from tracks: [Track], albumIDs: [String?]) -> [Album] {
        var groups: [String: [Int]] = [:]
        var order: [String] = []
        for (index, id) in albumIDs.enumerated() {
            guard let id else { continue }
            if groups[id] == nil {
                order.append(id)
            }
            groups[id, default: []].append(index)
        }
        let albums = order.compactMap { id -> Album? in
            guard let indices = groups[id], let firstIndex = indices.first else { return nil }
            let songs = indices.map { tracks[$0] }
            let first = tracks[firstIndex]
            let sorted = songs.sorted {
                $0.discTrackOrder != $1.discTrackOrder
                    ? $0.discTrackOrder < $1.discTrackOrder
                    : $0.fileName.localizedStandardCompare($1.fileName) == .orderedAscending
            }
            let artist: String
            if !first.albumArtist.isEmpty {
                artist = first.albumArtist
            } else {
                let names = Set(songs.map(\.displayArtist))
                artist = names.count == 1 ? first.displayArtist : "Various Artists"
            }
            let years = songs.compactMap(\.year).filter { $0 > 0 }
            let year = Dictionary(grouping: years, by: { $0 }).max { $0.value.count < $1.value.count }?.key
            let formats = Set(songs.map(\.formatSummary))
            return Album(id: id,
                         title: first.album,
                         artist: artist,
                         year: year,
                         trackIDs: sorted.map(\.id),
                         coverTrackID: (sorted.first(where: \.hasArtwork) ?? sorted.first)?.id,
                         duration: songs.reduce(0) { $0 + $1.duration },
                         format: formats.count == 1 ? formats.first : nil)
        }
        return albums.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The people in a song's artist tag (or its album artist when that's empty).
    static func artistNames(of track: Track) -> [String] {
        names(in: track.artist.isEmpty ? track.albumArtist : track.artist)
    }

    /// "A, B feat. C" → ["A", "B", "C"].
    static func names(in raw: String) -> [String] {
        guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        var text = raw
        for separator in [" feat. ", " feat ", " ft. ", " featuring "] {
            text = text.replacingOccurrences(of: separator, with: ",", options: .caseInsensitive)
        }
        text = text.replacingOccurrences(of: ";", with: ",")
        var seen = Set<String>()
        var names: [String] = []
        for part in text.split(separator: ",") {
            let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = fold(name)
            guard !name.isEmpty, seen.insert(key).inserted else { continue }
            names.append(name)
        }
        return names
    }

    private static func makeArtists(from tracks: [Track], albumIDs: [String?], albums: [Album],
                                    folds: inout FoldCache) -> [Artist] {
        var songsByArtist: [String: [Int]] = [:]
        var names: [String: String] = [:]
        // Most songs share their artist tag with others: split each tag once.
        var namesInTag: [String: [String]] = [:]
        for (index, track) in tracks.enumerated() {
            let tag = track.artist.isEmpty ? track.albumArtist : track.artist
            let found: [String]
            if let known = namesInTag[tag] {
                found = known
            } else {
                found = Self.names(in: tag)
                namesInTag[tag] = found
            }
            for name in found {
                let key = folds.fold(name)
                songsByArtist[key, default: []].append(index)
                if names[key] == nil {
                    names[key] = name
                }
            }
        }
        let albumOrder = Dictionary(albums.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let albumRank = albumIDs.map { id in id.flatMap { albumOrder[$0] } ?? Int.max }
        let artists = songsByArtist.compactMap { key, indices -> Artist? in
            guard let name = names[key] else { return nil }
            let sorted = indices.sorted { left, right in
                if albumRank[left] != albumRank[right] {
                    return albumRank[left] < albumRank[right]
                }
                let a = tracks[left]
                let b = tracks[right]
                if a.discTrackOrder != b.discTrackOrder {
                    return a.discTrackOrder < b.discTrackOrder
                }
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
            var artistAlbums: [String] = []
            var seen = Set<String>()
            for index in sorted {
                if let id = albumIDs[index], seen.insert(id).inserted {
                    artistAlbums.append(id)
                }
            }
            let firstWithArt = sorted.first { tracks[$0].hasArtwork } ?? sorted.first
            return Artist(id: key,
                          name: name,
                          trackIDs: sorted.map { tracks[$0].id },
                          albumIDs: artistAlbums,
                          coverTrackID: firstWithArt.map { tracks[$0].id })
        }
        return artists.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension LibraryModel {
    private var catalog: Catalog.Snapshot {
        if let cached = catalogCache, cached.version == tracksVersion {
            return cached
        }
        let snapshot = Catalog.build(from: tracks, version: tracksVersion)
        catalogCache = snapshot
        return snapshot
    }

    var albums: [Album] { catalog.albums }
    var artists: [Artist] { catalog.artists }

    func album(id: String) -> Album? {
        catalog.albumsByID[id]
    }

    func artist(id: String) -> Artist? {
        catalog.artistsByID[id]
    }

    /// The album a song is on, if its tags name one.
    func album(of track: Track) -> Album? {
        Catalog.albumID(of: track).flatMap { album(id: $0) }
    }

    func tracks(ids: [Int64]) -> [Track] {
        ids.compactMap { track(id: $0) }
    }
}

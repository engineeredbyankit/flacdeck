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
        let albums = makeAlbums(from: tracks)
        let artists = makeArtists(from: tracks, albums: albums)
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

    private static func makeAlbums(from tracks: [Track]) -> [Album] {
        var groups: [String: [Track]] = [:]
        var order: [String] = []
        for track in tracks {
            guard let id = albumID(of: track) else { continue }
            if groups[id] == nil {
                order.append(id)
            }
            groups[id, default: []].append(track)
        }
        let albums = order.compactMap { id -> Album? in
            guard let songs = groups[id], let first = songs.first else { return nil }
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

    private static func makeArtists(from tracks: [Track], albums: [Album]) -> [Artist] {
        var songsByArtist: [String: [Track]] = [:]
        var names: [String: String] = [:]
        for track in tracks {
            for name in artistNames(of: track) {
                let key = fold(name)
                songsByArtist[key, default: []].append(track)
                if names[key] == nil {
                    names[key] = name
                }
            }
        }
        let albumOrder = Dictionary(albums.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let artists = songsByArtist.compactMap { key, songs -> Artist? in
            guard let name = names[key] else { return nil }
            let sorted = songs.sorted { left, right in
                let leftAlbum = albumID(of: left).flatMap { albumOrder[$0] } ?? Int.max
                let rightAlbum = albumID(of: right).flatMap { albumOrder[$0] } ?? Int.max
                if leftAlbum != rightAlbum {
                    return leftAlbum < rightAlbum
                }
                if left.discTrackOrder != right.discTrackOrder {
                    return left.discTrackOrder < right.discTrackOrder
                }
                return left.title.localizedStandardCompare(right.title) == .orderedAscending
            }
            var albumIDs: [String] = []
            for song in sorted {
                if let id = albumID(of: song), !albumIDs.contains(id) {
                    albumIDs.append(id)
                }
            }
            return Artist(id: key,
                          name: name,
                          trackIDs: sorted.map(\.id),
                          albumIDs: albumIDs,
                          coverTrackID: (sorted.first(where: \.hasArtwork) ?? sorted.first)?.id)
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

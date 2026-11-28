import AppKit
import Foundation
import Observation

/// A folder in the music folder tree, like Poweramp's Folders view.
nonisolated final class FolderNode: Identifiable, Hashable, @unchecked Sendable {
    let path: String
    let name: String
    fileprivate(set) var children: [FolderNode] = []
    /// Songs directly in this folder, in disc/track/file-name order.
    fileprivate(set) var trackIDs: [Int64] = []
    /// Songs in this folder and every folder below it.
    fileprivate(set) var totalCount = 0
    /// A song whose cover stands for the folder: the first one in it, or in its first subfolder.
    fileprivate(set) var coverTrackID: Int64?
    /// Every song directly in it is from one album: they go in track order and show track
    /// numbers. Other folders (a mix of singles) go by file name and number from 1.
    fileprivate(set) var isSingleAlbum = false
    /// Four songs from four different albums inside it, for a 2×2 cover. Empty when the
    /// folder is one album (or has fewer than four albums with covers): it shows one cover.
    fileprivate(set) var mosaicTrackIDs: [Int64] = []

    var id: String { path }

    init(path: String, name: String) {
        self.path = path
        self.name = name
    }

    // Every rescan builds a new tree. Comparing by identity (not by path) lets SwiftUI see
    // that a folder screen now shows a new node, so it redraws with the new songs.
    static func == (lhs: FolderNode, rhs: FolderNode) -> Bool {
        lhs === rhs
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

/// A folder and how deep it sits under the music folder.
struct FolderEntry: Identifiable {
    let node: FolderNode
    let depth: Int

    var id: String { node.path }
}

/// The library as the screens see it: every song, the folder tree and search.
@Observable
final class LibraryModel {
    private(set) var tracks: [Track] = []
    private(set) var root: FolderNode?
    private(set) var rootURL: URL?
    private(set) var isScanning = false
    private(set) var statusText = ""
    private(set) var needsFolderChoice = false
    private(set) var isLoaded = false
    /// The music folder is being watched, so changes show up on their own.
    private(set) var isWatching = false
    /// When the library was last checked against the folder, and what changed.
    private(set) var lastScanAt: Date?
    private(set) var lastScanNote = ""
    /// Whether to watch the folder (Settings → Library). Set before `start()`.
    @ObservationIgnored var watchEnabled = true
    /// Goes up every time the song list changes, so lists know when to rebuild.
    private(set) var tracksVersion = 0

    @ObservationIgnored private var byID: [Int64: Track] = [:]
    @ObservationIgnored private var byPath: [String: Track] = [:]
    @ObservationIgnored private var folders: [String: FolderNode] = [:]
    @ObservationIgnored private var searchIndex: [(id: Int64, text: String)] = []
    @ObservationIgnored private var database: LibraryDatabase?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var watchedPath: String?
    @ObservationIgnored private var rescanQueued = false
    /// Counts scans, so a late progress update from a finished scan is dropped.
    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var recentlyAddedCache: (version: Int, ids: [Int64])?
    /// Albums and artists, built again when the songs change (see Catalog.swift).
    @ObservationIgnored var catalogCache: Catalog.Snapshot?

    /// The library index, shared with the history and the playlists.
    var databaseHandle: LibraryDatabase? { database }

    private static let rootKey = "libraryRootPath"

    // MARK: Start-up

    func start() async {
        guard database == nil else { return }
        do {
            let opened = try LibraryDatabase(url: AppPaths.databaseURL)
            database = opened
            let cached = try await Task.detached(priority: .userInitiated) { try opened.allTracks() }.value
            apply(cached)
            DebugLog.log("Library index: \(cached.count) songs")
        } catch {
            statusText = "Couldn't open the library index: \(error.localizedDescription)"
            DebugLog.log(statusText)
            return
        }
        isLoaded = true

        let saved = UserDefaults.standard.string(forKey: Self.rootKey)
        // Looking inside Documents can wait on macOS's permission prompt, so it runs off the main thread.
        let found = await Task.detached(priority: .userInitiated) { Self.findRoot(saved: saved) }.value
        if let found {
            useRoot(found.url, remember: found.remember)
        } else {
            needsFolderChoice = true
            DebugLog.log("No music folder yet, asking")
        }
    }

    nonisolated private static func findRoot(saved: String?) -> (url: URL, remember: Bool)? {
        let fileManager = FileManager.default
        func isFolder(_ path: String) -> Bool {
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue
        }
        #if DEBUG
        // .debug/library-root.txt points debug builds at a test folder.
        let overrideFile = DebugLog.folder.appending(path: "library-root.txt")
        if let text = try? String(contentsOf: overrideFile, encoding: .utf8) {
            let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !path.isEmpty, isFolder(path) {
                DebugLog.log("Using the test music folder \(path)")
                return (URL(fileURLWithPath: path, isDirectory: true), false)
            }
        }
        #endif
        if let saved, isFolder(saved) {
            return (URL(fileURLWithPath: saved, isDirectory: true), true)
        }
        let documents = fileManager.homeDirectoryForCurrentUser.appending(path: "Documents", directoryHint: .isDirectory)
        let entries = (try? fileManager.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        if let music = entries.first(where: { $0.lastPathComponent.lowercased() == "flac music" && isFolder($0.path(percentEncoded: false)) }) {
            return (music, true)
        }
        return nil
    }

    // MARK: Music folder

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose the folder with your music. Every folder inside it is included."
        panel.directoryURL = rootURL ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Documents")
        if panel.runModal() == .OK, let url = panel.url {
            useRoot(url, remember: true)
        }
    }

    private func useRoot(_ url: URL, remember: Bool) {
        let path = AppPaths.normalized(url)
        rootURL = URL(fileURLWithPath: path, isDirectory: true)
        needsFolderChoice = false
        if remember {
            UserDefaults.standard.set(path, forKey: Self.rootKey)
        }
        rebuildTree()
        watchedPath = path
        updateWatcher()
        DebugLog.log("Music folder: \(path)")
        rescan(reason: "start")
    }

    /// Settings → Library → "Watch for changes". Turning it back on catches up with
    /// anything that changed while it was off.
    func setWatching(_ enabled: Bool) {
        guard enabled != watchEnabled else { return }
        watchEnabled = enabled
        updateWatcher()
        if enabled {
            rescan(reason: "watching again")
        }
    }

    private func updateWatcher() {
        watcher?.stop()
        watcher = nil
        isWatching = false
        guard watchEnabled, let path = watchedPath else {
            DebugLog.log("Not watching the music folder")
            return
        }
        let newWatcher = FolderWatcher(path: path) { [weak self] in
            Task { @MainActor [weak self] in
                self?.rescan(reason: "folder changed")
            }
        }
        if newWatcher.start() {
            watcher = newWatcher
            isWatching = true
            DebugLog.log("Watching \(path) for changes")
        }
    }

    // MARK: Scanning

    func rescan(reason: String) {
        guard let rootURL, let database else { return }
        if isScanning {
            rescanQueued = true
            return
        }
        isScanning = true
        statusText = "Looking for songs…"
        scanGeneration += 1
        let generation = scanGeneration
        Task {
            let progress: @Sendable (Int, Int) -> Void = { done, total in
                Task { @MainActor in
                    guard self.isScanning, self.scanGeneration == generation else { return }
                    self.statusText = "Reading tags: \(done) of \(total)"
                }
            }
            do {
                let summary = try await Task.detached(priority: .utility) {
                    try await LibraryScanner.scan(root: rootURL, database: database, progress: progress)
                }.value
                if summary.changed || tracks.count != summary.filesFound - summary.unreadable {
                    let all = try await Task.detached(priority: .userInitiated) { try database.allTracks() }.value
                    apply(all)
                }
                // A cover.jpg added to a folder is picked up now, not at the next launch.
                ArtworkStore.shared.forgetMisses()
                statusText = ""
                lastScanAt = Date()
                lastScanNote = summary.changeText
                DebugLog.log("Scan (\(reason)): \(summary.text)")
            } catch {
                statusText = "Scan failed: \(error.localizedDescription)"
                DebugLog.log(statusText)
            }
            isScanning = false
            if rescanQueued {
                rescanQueued = false
                rescan(reason: "changes during scan")
            }
        }
    }

    private func apply(_ newTracks: [Track]) {
        let sorted = newTracks.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        tracks = sorted
        byID = Dictionary(sorted.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        byPath = Dictionary(sorted.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        searchIndex = sorted.map { (id: $0.id, text: $0.searchText) }
        tracksVersion += 1
        rebuildTree()
    }

    private func rebuildTree() {
        guard let rootURL else {
            root = nil
            folders = [:]
            return
        }
        let rootPath = AppPaths.normalized(rootURL)
        let rootNode = FolderNode(path: rootPath, name: rootURL.lastPathComponent)
        var nodes: [String: FolderNode] = [rootPath: rootNode]

        func node(for path: String) -> FolderNode {
            if let existing = nodes[path] {
                return existing
            }
            let created = FolderNode(path: path, name: (path as NSString).lastPathComponent)
            nodes[path] = created
            let parentPath = (path as NSString).deletingLastPathComponent
            let parent = (parentPath != path && parentPath.count >= rootPath.count) ? node(for: parentPath) : rootNode
            parent.children.append(created)
            return created
        }

        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        for track in tracks where track.folder == rootPath || track.folder.hasPrefix(prefix) {
            node(for: track.folder).trackIDs.append(track.id)
        }

        let lookup = byID
        func finish(_ folder: FolderNode) -> Int {
            folder.children.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let albums = Set(folder.trackIDs.compactMap { lookup[$0]?.album.lowercased() })
            folder.isSingleAlbum = folder.trackIDs.count > 1 && albums.count == 1 && albums.first?.isEmpty == false
            let byTrackNumber = folder.isSingleAlbum
            folder.trackIDs.sort { first, second in
                guard let a = lookup[first], let b = lookup[second] else { return first < second }
                if byTrackNumber && a.discTrackOrder != b.discTrackOrder {
                    return a.discTrackOrder < b.discTrackOrder
                }
                return a.fileName.localizedStandardCompare(b.fileName) == .orderedAscending
            }
            folder.totalCount = folder.trackIDs.count + folder.children.reduce(0) { $0 + finish($1) }
            folder.coverTrackID = folder.trackIDs.first ?? folder.children.lazy.compactMap(\.coverTrackID).first
            var picks: [Int64] = []
            var pickedAlbums = Set<String>()
            func collect(_ node: FolderNode) {
                for id in node.trackIDs where picks.count < 4 {
                    guard let track = lookup[id], track.hasArtwork else { continue }
                    let album = track.album.lowercased()
                    if pickedAlbums.insert(album.isEmpty ? "file:" + track.path : album).inserted {
                        picks.append(id)
                    }
                }
                for child in node.children where picks.count < 4 {
                    collect(child)
                }
            }
            collect(folder)
            folder.mosaicTrackIDs = picks.count == 4 ? picks : []
            return folder.totalCount
        }
        _ = finish(rootNode)
        folders = nodes
        root = rootNode
    }

    // MARK: Lookups

    func track(id: Int64) -> Track? { byID[id] }

    func track(path: String) -> Track? { byPath[path] }

    func folder(at path: String) -> FolderNode? { folders[path] }

    /// Every folder under the music folder, parents before children, with their depth.
    func flattenedFolders() -> [FolderEntry] {
        guard let root else { return [] }
        var result: [FolderEntry] = []
        func walk(_ node: FolderNode, depth: Int) {
            for child in node.children {
                result.append(FolderEntry(node: child, depth: depth))
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return result
    }

    /// The newest songs, by the day they were put in their folder (Finder's Date Added).
    func recentlyAdded(limit: Int) async -> [Track] {
        if let cache = recentlyAddedCache, cache.version == tracksVersion {
            return cache.ids.prefix(limit).compactMap { byID[$0] }
        }
        let version = tracksVersion
        let snapshot = tracks.map { (id: $0.id, path: $0.path, fallback: $0.addedAt) }
        let ordered = await Task.detached(priority: .utility) { () -> [Int64] in
            var dated: [(id: Int64, date: Double)] = []
            dated.reserveCapacity(snapshot.count)
            for item in snapshot {
                let url = URL(fileURLWithPath: item.path)
                let added = (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
                dated.append((item.id, added?.timeIntervalSince1970 ?? item.fallback))
            }
            return dated.sorted { $0.date > $1.date }.prefix(200).map(\.id)
        }.value
        recentlyAddedCache = (version, ordered)
        return ordered.prefix(limit).compactMap { byID[$0] }
    }

    /// Songs directly in `folder`.
    func songs(in folder: FolderNode) -> [Track] {
        folder.trackIDs.compactMap { byID[$0] }
    }

    /// Songs in `folder` and all folders below it, folder by folder.
    func allSongs(under folder: FolderNode) -> [Track] {
        songs(in: folder) + folder.children.flatMap { allSongs(under: $0) }
    }

    /// Every word must match the title, artist, album, genre, file or folder name.
    /// Songs whose title matches come first.
    func search(_ query: String) -> [Track] {
        let folded = query.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        let terms = folded.split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return [] }
        let matches = searchIndex.filter { entry in terms.allSatisfy { entry.text.contains($0) } }.compactMap { byID[$0.id] }
        let titleFirst = matches.filter { track in
            let title = track.title.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            return terms.allSatisfy { title.contains($0) }
        }
        let titleIDs = Set(titleFirst.map(\.id))
        return titleFirst + matches.filter { !titleIDs.contains($0.id) }
    }

    /// Counts for the debug log.
    func summaryLines() -> [String] {
        var lines = ["\(tracks.count) songs in \(max(folders.count - 1, 0)) folders, root \(rootURL?.path(percentEncoded: false) ?? "none")"]
        let formats = Dictionary(grouping: tracks, by: \.formatSummary).mapValues(\.count).sorted { $0.value > $1.value }
        lines.append("formats: " + formats.map { "\($0.key) ×\($0.value)" }.joined(separator: ", "))
        let lyrics = tracks.filter(\.hasEmbeddedLyrics).count
        let artwork = tracks.filter(\.hasArtwork).count
        lines.append("embedded lyrics: \(lyrics), embedded artwork: \(artwork)")
        let noArtist = tracks.filter { $0.artist.isEmpty }.count
        let noAlbum = tracks.filter { $0.album.isEmpty }.count
        lines.append("missing artist: \(noArtist), missing album: \(noAlbum)")
        return lines
    }
}

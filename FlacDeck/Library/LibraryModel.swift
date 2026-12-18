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

/// What the screens show, worked out off the main thread from every song in the index.
nonisolated struct LibraryContents: Sendable {
    /// Songs in music folders that are connected, by title.
    var visible: [Track] = []
    var searchIndex: [SearchEntry] = []
    var root: FolderNode?
    var folders: [String: FolderNode] = [:]
    /// Songs per music folder, connected or not.
    var songCounts: [String: Int] = [:]
    /// Albums and artists of the visible songs, built here so a big library doesn't build
    /// them on the main thread.
    var catalog: Catalog.Snapshot?
}

/// The library as the screens see it: the music folders, their songs, the folder tree and search.
///
/// There can be several music folders, on the Mac or on drives. A folder that isn't there
/// (a drive that isn't plugged in) keeps its songs in the index, hidden, and they come back
/// as soon as it's connected again, without reading their tags again.
@Observable
final class LibraryModel {
    /// Songs you can play: the ones in music folders that are connected. All Songs, Albums,
    /// Artists, Folders, Home and search show these.
    private(set) var tracks: [Track] = []
    /// The music folders, in the order they were added (Settings → Library).
    private(set) var musicFolders: [MusicFolder] = []
    /// "folder/" for each music folder whose songs can't play right now.
    private(set) var unavailablePrefixes: [String] = []
    /// The top of Folders: the music folder itself when there's one, or a node holding all of them.
    private(set) var root: FolderNode?
    private(set) var isScanning = false
    private(set) var statusText = ""
    private(set) var needsFolderChoice = false
    private(set) var isLoaded = false
    /// The music folders are watched, so changes show up on their own.
    private(set) var isWatching = false
    /// When the library was last checked against a music folder, and what changed.
    private(set) var lastScanAt: Date?
    private(set) var lastScanNote = ""
    /// Whether to watch the folders (Settings → Library). Set before `start()`.
    @ObservationIgnored var watchEnabled = true
    /// Goes up every time the song list changes, so lists know when to rebuild.
    private(set) var tracksVersion = 0
    /// Called with a drive's path when it's about to be ejected, so the player can let go of
    /// a song on it. Runs before the eject goes on, so it must be quick.
    @ObservationIgnored var onDriveEject: ((String) -> Void)?

    /// Every song in the index, connected or not, by title.
    @ObservationIgnored private var allTracks: [Track] = []
    @ObservationIgnored private var allSearch: [SearchEntry] = []
    @ObservationIgnored private var indexByID: [Int64: Int] = [:]
    @ObservationIgnored private var indexByPath: [String: Int] = [:]
    @ObservationIgnored private var folders: [String: FolderNode] = [:]
    @ObservationIgnored private var searchIndex: [SearchEntry] = []
    @ObservationIgnored private var database: LibraryDatabase?
    @ObservationIgnored private var watchers: [String: FolderWatcher] = [:]
    @ObservationIgnored private var scanQueue: [(path: String, reason: String)] = []
    @ObservationIgnored private var scanningPath: String?
    /// Counts scans, so a late progress update from a finished scan is dropped.
    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var stateCheckGeneration = 0
    @ObservationIgnored private var scanAllAfterCheck = false
    @ObservationIgnored private var pendingAll: [Track]?
    @ObservationIgnored private var rebuildAgain = false
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    @ObservationIgnored private var recentlyAddedCache: (version: Int, ids: [Int64])?
    /// Albums and artists, built again when the songs change (see Catalog.swift).
    @ObservationIgnored var catalogCache: Catalog.Snapshot?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var ejectWatcher: DriveEjectWatcher?
    #if DEBUG
    /// .debug/library-root.txt names a test music folder, which isn't saved.
    @ObservationIgnored private var usesTestFolder = false
    #endif

    /// The library index, shared with the history and the playlists.
    var databaseHandle: LibraryDatabase? { database }

    private static let foldersKey = "musicFolders"
    /// FlacDeck 1.1 and earlier had one music folder. It's read once to move it over and left
    /// as it is, so going back to an older FlacDeck still works.
    private static let oldRootKey = "libraryRootPath"

    // MARK: Start-up

    func start() async {
        guard database == nil else { return }
        let all: [Track]
        do {
            let opened = try LibraryDatabase(url: AppPaths.databaseURL)
            database = opened
            ScannedGains.shared.load((try? opened.scannedGains()) ?? [])
            async let order = Task.detached(priority: .userInitiated) { Self.loadOrder() }.value
            all = try await Task.detached(priority: .userInitiated) { try opened.allTracks() }.value
            savedOrder = await order
            DebugLog.log("Library index: \(all.count) songs")
        } catch {
            statusText = "Couldn't open the library index: \(error.localizedDescription)"
            DebugLog.log(statusText)
            return
        }

        var paths = Self.savedFolders()
        #if DEBUG
        if let test = Self.debugTestFolder() {
            DebugLog.log("Using the test music folder \(test)")
            paths = [test]
            usesTestFolder = true
        }
        #endif
        var firstFound = false
        if paths.isEmpty {
            // First launch: a "Flac Music" folder in Documents is used on its own. Looking
            // inside Documents can wait on macOS's permission prompt, so it runs off the main thread.
            if let found = await Task.detached(priority: .userInitiated, operation: { Self.findStarterFolder() }).value {
                paths = [found]
                firstFound = true
                DebugLog.log("Found \(found) on first launch")
            }
        }
        setFolders(paths)
        if firstFound {
            saveFolders()
        }
        // Look at the folders before the songs show, so a drive that isn't plugged in doesn't
        // flash its songs for a moment. That takes a few milliseconds, but a drive can wait on
        // macOS's permission prompt: after 300 ms the songs show anyway while it's checked.
        if let states = await Self.quickCheck(musicFolders.map(\.path), within: .milliseconds(300)) {
            for (path, state) in states {
                if let index = musicFolders.firstIndex(where: { $0.path == path }) {
                    musicFolders[index].state = state
                }
            }
            updateUnavailable()
            DebugLog.log("Music folders at start: " + states.map { "\(($0.path as NSString).lastPathComponent) \($0.state)" }.joined(separator: ", "))
        }
        await rebuild(with: all).value
        isLoaded = true
        guard !musicFolders.isEmpty else {
            needsFolderChoice = true
            DebugLog.log("No music folder yet, asking")
            return
        }
        DebugLog.log("Music folders: " + musicFolders.map(\.path).joined(separator: ", "))
        #if DEBUG
        let removeOutside = !usesTestFolder
        #else
        let removeOutside = true
        #endif
        if removeOutside {
            await removeSongsOutsideFolders()
        }
        watchDrives()
        refreshStates(reason: "start", scanAll: true)
    }

    /// The saved music folders. The first time, the one folder of FlacDeck 1.1 is moved over.
    private static func savedFolders() -> [String] {
        let store = AppDefaults.store
        if let saved = store.stringArray(forKey: foldersKey) {
            return saved
        }
        if let old = store.string(forKey: oldRootKey), !old.isEmpty {
            store.set([old], forKey: foldersKey)
            DebugLog.log("Moved the music folder over from FlacDeck 1.1: \(old)")
            return [old]
        }
        return []
    }

    #if DEBUG
    nonisolated private static func debugTestFolder() -> String? {
        let file = DebugLog.folder.appending(path: "library-root.txt")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : AppPaths.normalized(URL(fileURLWithPath: path, isDirectory: true))
    }
    #endif

    /// ~/Documents/Flac Music (any capitalization), when it's there.
    nonisolated private static func findStarterFolder() -> String? {
        let fileManager = FileManager.default
        let documents = fileManager.homeDirectoryForCurrentUser.appending(path: "Documents", directoryHint: .isDirectory)
        let entries = (try? fileManager.contentsOfDirectory(at: documents, includingPropertiesForKeys: [.isDirectoryKey],
                                                             options: [.skipsHiddenFiles])) ?? []
        let music = entries.first { entry in
            entry.lastPathComponent.lowercased() == "flac music"
                && (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        return music.map { AppPaths.normalized($0) }
    }

    /// The folders' states, or nil when checking them takes longer than `limit`.
    nonisolated private static func quickCheck(_ paths: [String], within limit: Duration) async -> [(path: String, state: MusicFolder.State)]? {
        guard !paths.isEmpty else { return [] }
        let once = OnceFlag()
        return await withCheckedContinuation { continuation in
            Task.detached(priority: .userInitiated) {
                let states = paths.map { (path: $0, state: MusicFolder.check($0)) }
                if once.claim() {
                    continuation.resume(returning: states)
                }
            }
            Task.detached(priority: .userInitiated) {
                try? await Task.sleep(for: limit)
                if once.claim() {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// Songs left from a music folder that's no longer in the list (removed while FlacDeck
    /// was closed) come out of the index.
    private func removeSongsOutsideFolders() async {
        guard let database else { return }
        let paths = musicFolders.map(\.path)
        do {
            let removed = try await Task.detached(priority: .utility) { () -> Int in
                let ids = try database.trackIDs(outside: paths)
                try database.deleteTracks(ids: ids)
                return ids.count
            }.value
            if removed > 0 {
                DebugLog.log("Took out \(removed) songs that aren't in any music folder")
                await reloadFromDatabase()
            }
        } catch {
            DebugLog.log("Couldn't tidy the index: \(error.localizedDescription)")
        }
    }

    // MARK: Music folders

    /// Settings → Add Folder… and the first-run screen. Several folders can be picked at once.
    func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = musicFolders.isEmpty ? "Use This Folder" : "Add"
        panel.message = "Choose a folder with your music. Every folder inside it is included. Folders on other drives work too."
        panel.directoryURL = musicFolders.last.map { URL(fileURLWithPath: $0.path, isDirectory: true).deletingLastPathComponent() }
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Documents")
        guard panel.runModal() == .OK else { return }
        addChosenFolders(panel.urls.map { AppPaths.normalized($0) })
    }

    /// Adds the folders picked in the panel, and says which ones were left out.
    func addChosenFolders(_ paths: [String]) {
        let skipped = addFolders(paths)
        guard !skipped.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = skipped.count == 1 ? "This folder is already in your library" : "These folders are already in your library"
        alert.informativeText = skipped.map { item in
            let folderName = (item.path as NSString).lastPathComponent
            return item.path == item.inside
                ? "“\(folderName)” is one of your music folders already."
                : "“\(folderName)” is inside “\(name(ofFolder: item.inside))”."
        }.joined(separator: "\n")
        alert.runModal()
    }

    /// Adds music folders and returns the ones left out because they're inside a music folder
    /// already. A folder that holds music folders takes their place; their songs stay.
    @discardableResult
    func addFolders(_ paths: [String]) -> [(path: String, inside: String)] {
        var list = musicFolders.map(\.path)
        var skipped: [(path: String, inside: String)] = []
        var added: [String] = []
        for path in paths {
            if let outer = list.first(where: { MusicFolder.path(path, isInside: $0) }) {
                skipped.append((path, outer))
                continue
            }
            let inner = list.filter { MusicFolder.path($0, isInside: path) }
            if !inner.isEmpty {
                DebugLog.log("\(path) takes the place of \(inner.joined(separator: ", "))")
            }
            list.removeAll { inner.contains($0) }
            list.append(path)
            added.append(path)
        }
        guard !added.isEmpty else { return skipped }
        setFolders(list)
        saveFolders()
        needsFolderChoice = false
        DebugLog.log("Added music folders: \(added.joined(separator: ", "))")
        watchDrives()
        rebuild()
        refreshStates(reason: "folder added")
        return skipped
    }

    /// Settings → Remove: the folder's songs leave the library. The files stay where they are,
    /// and playlists keep their place for them.
    func removeFolder(_ path: String) {
        guard musicFolders.contains(where: { $0.path == path }) else { return }
        setFolders(musicFolders.map(\.path).filter { $0 != path })
        saveFolders()
        scanQueue.removeAll { $0.path == path }
        updateWatchers()
        DebugLog.log("Removed music folder \(path)")
        if musicFolders.isEmpty {
            needsFolderChoice = true
        }
        rebuild()
        guard let database else { return }
        Task {
            do {
                let removed = try await Task.detached(priority: .userInitiated) { try database.deleteTracks(under: path) }.value
                DebugLog.log("Took \(removed) songs out of the library")
            } catch {
                DebugLog.log("Couldn't take the songs out: \(error.localizedDescription)")
            }
            await reloadFromDatabase()
        }
    }

    /// The display name of a music folder (or the folder's own name).
    func name(ofFolder path: String) -> String {
        musicFolders.first { $0.path == path }?.name ?? (path as NSString).lastPathComponent
    }

    /// The music folder `path` is in, or is.
    func musicFolder(containing path: String) -> MusicFolder? {
        musicFolders.first { $0.contains(path) }
    }

    private func setFolders(_ paths: [String]) {
        let names = MusicFolder.displayNames(for: paths)
        let old = musicFolders
        musicFolders = paths.enumerated().map { index, path in
            let previous = old.first { $0.path == path }
            return MusicFolder(path: path, name: names[index], state: previous?.state ?? .checking,
                               songCount: previous?.songCount ?? 0)
        }
        updateUnavailable()
    }

    private func saveFolders() {
        #if DEBUG
        if usesTestFolder { return }
        #endif
        AppDefaults.store.set(musicFolders.map(\.path), forKey: Self.foldersKey)
    }

    private func updateUnavailable() {
        let prefixes = musicFolders.filter { !$0.isAvailable }.map { $0.path == "/" ? "/" : $0.path + "/" }
        if prefixes != unavailablePrefixes {
            unavailablePrefixes = prefixes
        }
    }

    // MARK: Connected or not

    /// Looks at every music folder again: drives plugged in or out, folders moved back.
    /// Folders that just connected get scanned; with `scanAll`, every connected one does.
    func refreshStates(reason: String, scanAll: Bool = false) {
        guard !musicFolders.isEmpty else { return }
        if scanAll {
            scanAllAfterCheck = true
        }
        stateCheckGeneration += 1
        let generation = stateCheckGeneration
        let paths = musicFolders.map(\.path)
        Task {
            let states = await Task.detached(priority: .userInitiated) {
                paths.map { (path: $0, state: MusicFolder.check($0)) }
            }.value
            // A newer check is on its way; it uses the newest list.
            guard generation == stateCheckGeneration else { return }
            applyStates(states, reason: reason)
        }
    }

    private func applyStates(_ states: [(path: String, state: MusicFolder.State)], reason: String) {
        var visibilityChanged = false
        var connected: [String] = []
        for (path, state) in states {
            guard let index = musicFolders.firstIndex(where: { $0.path == path }) else { continue }
            let old = musicFolders[index]
            guard old.state != state else { continue }
            musicFolders[index].state = state
            DebugLog.log("Music folder \(path): \(old.state) → \(state) (\(reason))")
            if musicFolders[index].isAvailable != old.isAvailable {
                visibilityChanged = true
            }
            if state == .connected {
                connected.append(path)
            }
        }
        updateUnavailable()
        updateWatchers()
        if visibilityChanged {
            rebuild()
            // Covers of songs on a drive that's back can be found again.
            ArtworkStore.shared.forgetMisses()
        }
        let scanAll = scanAllAfterCheck
        scanAllAfterCheck = false
        let toScan = scanAll ? musicFolders.filter { $0.state == .connected }.map(\.path) : connected
        for path in toScan {
            queueScan(path, reason: scanAll ? reason : "connected")
        }
    }

    /// Mounts, unmounts and wake-ups check the folders again; so does coming back to FlacDeck.
    private func watchDrives() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, String)] = [
            (NSWorkspace.didMountNotification, "drive connected"),
            (NSWorkspace.didUnmountNotification, "drive disconnected"),
            (NSWorkspace.didRenameVolumeNotification, "drive renamed"),
            (NSWorkspace.didWakeNotification, "Mac woke up"),
        ]
        for (name, reason) in events {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refreshStates(reason: reason)
                }
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshStates(reason: "FlacDeck active")
            }
        })
        ejectWatcher = DriveEjectWatcher { [weak self] volumePath in
            self?.onDriveEject?(volumePath)
        }
    }

    /// False for songs in a music folder that isn't connected right now.
    func isAvailable(_ track: Track) -> Bool {
        isAvailable(path: track.path)
    }

    func isAvailable(path: String) -> Bool {
        !unavailablePrefixes.contains { path.hasPrefix($0) }
    }

    // MARK: Watching

    /// Settings → Library → "Watch for changes". Turning it back on catches up with
    /// anything that changed while it was off.
    func setWatching(_ enabled: Bool) {
        guard enabled != watchEnabled else { return }
        watchEnabled = enabled
        updateWatchers()
        if enabled {
            rescan(reason: "watching again")
        }
    }

    private func updateWatchers() {
        let wanted = watchEnabled ? Set(musicFolders.filter { $0.state == .connected }.map(\.path)) : []
        for (path, watcher) in watchers where !wanted.contains(path) {
            watcher.stop()
            watchers[path] = nil
            DebugLog.log("Not watching \(path)")
        }
        for path in wanted.sorted() where watchers[path] == nil {
            let watcher = FolderWatcher(path: path) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.folderChanged(path)
                }
            }
            if watcher.start() {
                watchers[path] = watcher
                DebugLog.log("Watching \(path) for changes")
            }
        }
        isWatching = !watchers.isEmpty
    }

    private func folderChanged(_ path: String) {
        guard musicFolders.contains(where: { $0.path == path }) else { return }
        queueScan(path, reason: "folder changed")
    }

    // MARK: Scanning

    /// Settings → Rescan Now: checks every music folder again.
    func rescan(reason: String) {
        refreshStates(reason: reason, scanAll: true)
    }

    private func queueScan(_ path: String, reason: String) {
        if !scanQueue.contains(where: { $0.path == path }) {
            scanQueue.append((path, reason))
        }
        processScans()
    }

    /// Scans the queued music folders one at a time.
    private func processScans() {
        guard scanningPath == nil, let database, !scanQueue.isEmpty else { return }
        let (path, reason) = scanQueue.removeFirst()
        guard let folder = musicFolders.first(where: { $0.path == path }), folder.state == .connected else {
            processScans()
            return
        }
        scanningPath = path
        isScanning = true
        statusText = "Looking for songs…"
        scanGeneration += 1
        let generation = scanGeneration
        let label = musicFolders.count > 1 ? "Reading tags in \(folder.name)" : "Reading tags"
        Task {
            let progress: @Sendable (Int, Int) -> Void = { done, total in
                Task { @MainActor in
                    guard self.scanningPath != nil, self.scanGeneration == generation else { return }
                    self.statusText = "\(label): \(done) of \(total)"
                }
            }
            do {
                let summary = try await Task.detached(priority: .utility) {
                    try await LibraryScanner.scan(folder: path, database: database, progress: progress)
                }.value
                if !musicFolders.contains(where: { $0.path == path }) {
                    // Removed while it was being scanned: take out what the scan put in.
                    _ = try? await Task.detached(priority: .userInitiated) { try database.deleteTracks(under: path) }.value
                    await reloadFromDatabase()
                } else {
                    if summary.folderState != .connected {
                        applyStates([(path, summary.folderState)], reason: "scan")
                    }
                    let known = musicFolders.first { $0.path == path }?.songCount ?? 0
                    let found = summary.filesFound - summary.unreadable
                    if summary.changed || (summary.folderState == .connected && summary.complete && known != found) {
                        await reloadFromDatabase()
                    }
                }
                // A cover.jpg added to a folder is picked up now, not at the next launch.
                ArtworkStore.shared.forgetMisses()
                statusText = ""
                lastScanAt = Date()
                lastScanNote = summary.changeText
                DebugLog.log("Scan of \(path) (\(reason)): \(summary.text)")
            } catch {
                statusText = "Scan failed: \(error.localizedDescription)"
                DebugLog.log(statusText)
            }
            scanningPath = nil
            isScanning = false
            processScans()
        }
    }

    private func reloadFromDatabase() async {
        guard let database else { return }
        do {
            let all = try await Task.detached(priority: .userInitiated) { try database.allTracks() }.value
            await rebuild(with: all).value
        } catch {
            DebugLog.log("Couldn't read the library index: \(error.localizedDescription)")
        }
    }

    // MARK: Building what the screens show

    /// Works out the songs, the tree and search again, off the main thread: with `all` after the
    /// index changed, or from the songs it has after a folder connected or disconnected.
    /// One build runs at a time; changes that come in meanwhile are picked up by one more.
    @discardableResult
    private func rebuild(with all: [Track]? = nil) -> Task<Void, Never> {
        if let all {
            pendingAll = all
        }
        rebuildAgain = true
        if let rebuildTask {
            return rebuildTask
        }
        let task = Task {
            await runRebuilds()
            rebuildTask = nil
        }
        rebuildTask = task
        return task
    }

    private func runRebuilds() async {
        while rebuildAgain {
            rebuildAgain = false
            let newAll = pendingAll
            pendingAll = nil
            let currentAll = allTracks
            let currentSearch = allSearch
            // Where each song was last time, so the sort mostly has runs that are in order already.
            let rank = indexByID.isEmpty ? savedOrder : indexByID
            savedOrder = [:]
            let folderList = musicFolders
            let nextVersion = tracksVersion + 1
            let started = Date()
            let built = await Task.detached(priority: .userInitiated) { () -> RebuildResult in
                var result = RebuildResult()
                var all = currentAll
                var search = currentSearch
                var timing: [String] = []
                var mark = Date()
                func lap(_ name: String) {
                    timing.append("\(name) \(Int(Date().timeIntervalSince(mark) * 1000))")
                    mark = Date()
                }
                if let newAll {
                    all = Self.sortedByTitle(newAll, rank: rank)
                    lap("sort")
                    search = all.map(SearchEntry.init(track:))
                    lap("search")
                    result.byID.reserveCapacity(all.count)
                    result.byPath.reserveCapacity(all.count)
                    for (index, track) in all.enumerated() {
                        result.byID[track.id] = index
                        result.byPath[track.path] = index
                    }
                    lap("lookups")
                    result.all = all
                    result.search = search
                    result.replacesAll = true
                }
                result.contents = Self.makeContents(all: all, search: search, musicFolders: folderList)
                lap("folders")
                result.contents.catalog = Catalog.build(from: result.contents.visible, version: nextVersion)
                lap("albums")
                result.timing = timing.joined(separator: ", ")
                return result
            }.value
            if built.replacesAll {
                allTracks = built.all
                allSearch = built.search
                indexByID = built.byID
                indexByPath = built.byPath
                saveOrder()
            }
            apply(built.contents)
            DebugLog.log("Library rebuilt in \(Int(Date().timeIntervalSince(started) * 1000)) ms (\(built.timing)): \(tracks.count) of \(allTracks.count) songs shown")
        }
    }

    /// Sorted by title, like Finder sorts names (numbers in order, case and accents ignored).
    /// Songs go in last time's order first and new ones after them, sorted on their own. Swift's
    /// sort merges runs that are already in order, so this costs a fraction of a full sort,
    /// which matters with a hundred thousand songs.
    nonisolated private static func sortedByTitle(_ tracks: [Track], rank: [Int64: Int]) -> [Track] {
        let byTitle: (Track, Track) -> Bool = { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        var known: [(rank: Int, track: Track)] = []
        var fresh: [Track] = []
        known.reserveCapacity(tracks.count)
        for track in tracks {
            if let position = rank[track.id] {
                known.append((position, track))
            } else {
                fresh.append(track)
            }
        }
        known.sort { $0.rank < $1.rank }
        fresh.sort(by: byTitle)
        var combined = known.map(\.track)
        combined.append(contentsOf: fresh)
        combined.sort(by: byTitle)
        return combined
    }

    // MARK: The saved order

    /// The songs' order by title, saved after it changes so the next launch sorts quickly.
    @ObservationIgnored private var savedOrder: [Int64: Int] = [:]
    nonisolated private static var orderURL: URL { AppPaths.supportFolder.appending(path: "LibraryOrder.bin") }

    private func saveOrder() {
        let ids = allTracks.map(\.id)
        Task.detached(priority: .background) {
            let data = ids.withUnsafeBufferPointer { Data(buffer: $0) }
            try? data.write(to: Self.orderURL, options: .atomic)
        }
    }

    nonisolated private static func loadOrder() -> [Int64: Int] {
        guard let data = try? Data(contentsOf: orderURL), data.count % MemoryLayout<Int64>.size == 0 else { return [:] }
        var rank: [Int64: Int] = [:]
        data.withUnsafeBytes { raw in
            let ids = raw.bindMemory(to: Int64.self)
            rank.reserveCapacity(ids.count)
            for (index, id) in ids.enumerated() {
                rank[id] = index
            }
        }
        return rank
    }

    private func apply(_ contents: LibraryContents) {
        tracks = contents.visible
        searchIndex = contents.searchIndex
        folders = contents.folders
        root = contents.root
        for index in musicFolders.indices {
            let count = contents.songCounts[musicFolders[index].path] ?? 0
            if musicFolders[index].songCount != count {
                musicFolders[index].songCount = count
            }
        }
        tracksVersion += 1
        if let catalog = contents.catalog, catalog.version == tracksVersion {
            catalogCache = catalog
        }
    }

    /// Splits every song by music folder, leaves out the ones that can't play and builds
    /// the folder tree. Runs off the main thread.
    nonisolated private static func makeContents(all: [Track], search: [SearchEntry], musicFolders: [MusicFolder]) -> LibraryContents {
        var contents = LibraryContents()
        let prefixes = musicFolders.map { $0.path == "/" ? "/" : $0.path + "/" }
        var owners: [Int] = []
        contents.visible.reserveCapacity(all.count)
        owners.reserveCapacity(all.count)
        for (index, track) in all.enumerated() {
            guard let owner = prefixes.firstIndex(where: { track.path.hasPrefix($0) }) else { continue }
            contents.songCounts[musicFolders[owner].path, default: 0] += 1
            guard musicFolders[owner].isAvailable else { continue }
            contents.visible.append(track)
            contents.searchIndex.append(index < search.count ? search[index] : SearchEntry(track: track))
            owners.append(owner)
        }

        // One node per music folder (even one that isn't connected), then every folder with songs.
        var nodes: [String: FolderNode] = [:]
        let tops = musicFolders.map { FolderNode(path: $0.path, name: $0.name) }
        for top in tops {
            nodes[top.path] = top
        }
        func node(for path: String, in top: FolderNode) -> FolderNode {
            if let existing = nodes[path] {
                return existing
            }
            let created = FolderNode(path: path, name: (path as NSString).lastPathComponent)
            nodes[path] = created
            let parentPath = (path as NSString).deletingLastPathComponent
            let parent = (parentPath != path && parentPath.count >= top.path.count) ? node(for: parentPath, in: top) : top
            parent.children.append(created)
            return created
        }
        for (index, track) in contents.visible.enumerated() {
            node(for: track.folder, in: tops[owners[index]]).trackIDs.append(track.id)
        }

        var position: [Int64: Int] = [:]
        position.reserveCapacity(contents.visible.count)
        for (index, track) in contents.visible.enumerated() {
            position[track.id] = index
        }
        let visible = contents.visible
        func lookup(_ id: Int64) -> Track? {
            position[id].map { visible[$0] }
        }
        func finish(_ folder: FolderNode) -> Int {
            folder.children.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let albums = Set(folder.trackIDs.compactMap { lookup($0)?.album.lowercased() })
            folder.isSingleAlbum = folder.trackIDs.count > 1 && albums.count == 1 && albums.first?.isEmpty == false
            let byTrackNumber = folder.isSingleAlbum
            folder.trackIDs.sort { first, second in
                guard let a = lookup(first), let b = lookup(second) else { return first < second }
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
                    guard let track = lookup(id), track.hasArtwork else { continue }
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
        for top in tops {
            _ = finish(top)
        }
        contents.folders = nodes
        if tops.count == 1 {
            contents.root = tops[0]
        } else if tops.count > 1 {
            // Several music folders: the top of Folders lists them, in the order they were added.
            let top = FolderNode(path: "", name: "Folders")
            top.children = tops
            top.totalCount = tops.reduce(0) { $0 + $1.totalCount }
            top.coverTrackID = tops.lazy.compactMap(\.coverTrackID).first
            contents.root = top
        }
        return contents
    }

    // MARK: Lookups

    func track(id: Int64) -> Track? {
        indexByID[id].map { allTracks[$0] }
    }

    /// Any song in the index, connected or not. Views that call this redraw when the songs change.
    /// The songs of an audio file: one, or the ones its CUE sheet lists, in order. Empty when
    /// it isn't in the library.
    func tracks(inFile path: String) -> [Track] {
        if let track = track(path: path) { return [track] }
        // Numbers in a sheet go up to 99.
        return (0...99).compactMap { track(path: CueFiles.songPath(path, $0)) }
    }

    func track(path: String) -> Track? {
        _ = tracksVersion
        return indexByPath[path].map { allTracks[$0] }
    }

    func folder(at path: String) -> FolderNode? { folders[path] }

    /// The pages Folders opens, from its top, to show `path`.
    func folderChain(to path: String) -> [String] {
        guard let top = musicFolder(containing: path) else { return [] }
        var chain: [String] = []
        var folder = path
        while folder != top.path && folder.count > top.path.count {
            chain.insert(folder, at: 0)
            folder = (folder as NSString).deletingLastPathComponent
        }
        if musicFolders.count > 1 {
            chain.insert(top.path, at: 0)
        }
        return chain
    }

    /// Where a folder page's Back button goes: the folder it's in, or "Folders" at the top.
    func parentTitle(of path: String) -> String {
        guard let top = musicFolder(containing: path), path != top.path else { return "Folders" }
        let parentPath = (path as NSString).deletingLastPathComponent
        if parentPath == top.path {
            return musicFolders.count > 1 ? top.name : "Folders"
        }
        return folder(at: parentPath)?.name ?? (parentPath as NSString).lastPathComponent
    }

    /// Every folder under the music folders, parents before children, with their depth.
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
            return cache.ids.prefix(limit).compactMap { track(id: $0) }
        }
        let version = tracksVersion
        let snapshot = tracks.map { (id: $0.id, path: $0.path, fallback: $0.addedAt) }
        let started = Date()
        let ordered = await Task.detached(priority: .utility) { () -> [Int64] in
            var dated: [(id: Int64, date: Double)] = []
            dated.reserveCapacity(snapshot.count)
            for item in snapshot {
                let url = URL(fileURLWithPath: CueFiles.filePath(item.path))
                let added = (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
                dated.append((item.id, added?.timeIntervalSince1970 ?? item.fallback))
            }
            return dated.sorted { $0.date > $1.date }.prefix(200).map(\.id)
        }.value
        recentlyAddedCache = (version, ordered)
        DebugLog.log("Recently added: \(snapshot.count) files looked at in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        return ordered.prefix(limit).compactMap { track(id: $0) }
    }

    /// Songs directly in `folder`.
    func songs(in folder: FolderNode) -> [Track] {
        folder.trackIDs.compactMap { track(id: $0) }
    }

    /// Songs in `folder` and all folders below it, folder by folder.
    func allSongs(under folder: FolderNode) -> [Track] {
        songs(in: folder) + folder.children.flatMap { allSongs(under: $0) }
    }

    /// Every word must match the title, artist, album, genre, file or folder name.
    /// Songs whose title matches come first.
    func search(_ query: String) -> [Track] {
        let terms = SearchEntry.fold(query).split(separator: " ").map { part -> String in
            var term = String(part)
            term.makeContiguousUTF8()
            return term
        }
        guard !terms.isEmpty else { return [] }
        var titleMatches: [Int64] = []
        var otherMatches: [Int64] = []
        for entry in searchIndex where terms.allSatisfy({ SearchEntry.contains(entry.text, $0) }) {
            if terms.allSatisfy({ SearchEntry.contains(entry.title, $0) }) {
                titleMatches.append(entry.id)
            } else {
                otherMatches.append(entry.id)
            }
        }
        return (titleMatches + otherMatches).compactMap { track(id: $0) }
    }

    /// Counts for the debug log.
    func summaryLines() -> [String] {
        var lines = ["\(tracks.count) songs shown of \(allTracks.count) in the index, \(max(folders.count - musicFolders.count, 0)) folders"]
        for folder in musicFolders {
            lines.append("music folder \(folder.name): \(folder.path), \(folder.state), \(folder.songCount) songs")
        }
        let formats = Dictionary(grouping: tracks, by: \.formatSummary).mapValues(\.count).sorted { $0.value > $1.value }
        lines.append("formats: " + formats.map { "\($0.key) ×\($0.value)" }.joined(separator: ", "))
        let lyrics = tracks.filter(\.hasEmbeddedLyrics).count
        let artwork = tracks.filter(\.hasArtwork).count
        lines.append("embedded lyrics: \(lyrics), embedded artwork: \(artwork)")
        let noArtist = tracks.filter { $0.artist.isEmpty }.count
        let noAlbum = tracks.filter { $0.album.isEmpty }.count
        lines.append("missing artist: \(noArtist), missing album: \(noAlbum)")
        lines.append("watching: \(watchers.keys.sorted().joined(separator: ", "))")
        return lines
    }
}

/// One song in search: its words and its title, folded (no case, accents or width).
nonisolated struct SearchEntry: Sendable {
    let id: Int64
    let text: String
    let title: String

    init(track: Track) {
        id = track.id
        var words = track.searchText
        words.makeContiguousUTF8()
        text = words
        title = Self.fold(track.title)
    }

    static func fold(_ text: String) -> String {
        var folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        folded.makeContiguousUTF8()
        return folded
    }

    /// Both sides are folded the same way, so a byte search finds what `contains` would,
    /// many times faster: search stays quick with a hundred thousand songs.
    static func contains(_ text: String, _ term: String) -> Bool {
        var text = text
        var term = term
        return text.withUTF8 { haystack in
            term.withUTF8 { needle in
                guard needle.count > 0 else { return true }
                guard haystack.count >= needle.count, let h = haystack.baseAddress, let n = needle.baseAddress else { return false }
                return memmem(h, haystack.count, n, needle.count) != nil
            }
        }
    }
}

/// One rebuild's result (see LibraryModel.rebuild).
nonisolated struct RebuildResult: Sendable {
    var all: [Track] = []
    var search: [SearchEntry] = []
    var timing = ""
    var byID: [Int64: Int] = [:]
    var byPath: [String: Int] = [:]
    var replacesAll = false
    var contents = LibraryContents()
}

/// True for the first caller only.
nonisolated final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            guard !claimed else { return false }
            claimed = true
            return true
        }
    }
}

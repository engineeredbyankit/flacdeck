import AppKit
import Foundation
import Observation
import os

nonisolated enum SidebarItem: Hashable, Sendable {
    case home
    case nowPlaying
    case folders
    case albums
    case artists
    case allSongs
    case favorites
    /// Every playlist as a page of its own (Gallery and Studio).
    case playlists
    case playlist(Int64)
}

/// Window-level state that menu commands also change.
@Observable
final class UIState {
    var sidebar: SidebarItem? = .home {
        didSet {
            if let sidebar, sidebar != .nowPlaying {
                lastLibrarySection = sidebar
            }
            if sidebar != oldValue {
                endSearch()
                // Each section opens at its top. Only the one opening: the pages of the one
                // closing stay as they are while its view goes away.
                switch sidebar {
                case .folders: folderPages = []
                case .albums: albumPages = []
                case .artists: artistPages = []
                default: break
                }
            }
        }
    }
    /// Where leaving Now Playing goes back to.
    @ObservationIgnored private var lastLibrarySection: SidebarItem = .home

    /// Now Playing is a sidebar section, so the split view swaps the detail column the normal
    /// way. (As a separate flag, an open folder stayed on screen over it.)
    /// False while search results are in its place, so a click on the song shows it again.
    var showNowPlaying: Bool {
        get { sidebar == .nowPlaying && !showsSearchResults }
        set {
            if newValue {
                endSearch()
                sidebar = .nowPlaying
            } else if sidebar == .nowPlaying {
                sidebar = lastLibrarySection
            }
        }
    }
    /// What's typed in the search field. While there's something, the results take the page's place.
    var searchText = ""
    var isSearching: Bool { !searchText.trimmingCharacters(in: .whitespaces).isEmpty }
    /// Follows isSearching, set by RootView.
    var showsSearchResults = false

    /// Clears the search field, so the page shows again. Opening anything does this, also what's
    /// in the section that's already open, and also while the window is closed.
    func endSearch() {
        searchText = ""
        showsSearchResults = false
    }
    /// The playlist being renamed or deleted. RootView asks.
    var renamingPlaylist: Int64?
    var deletingPlaylist: Int64?
    /// What's in the Rename dialog's field.
    var renameText = ""

    /// Opens the Rename dialog. The old name goes in first: then it's selected when the dialog
    /// opens, and typing replaces it.
    func askToRename(playlist id: Int64, named name: String) {
        renameText = name
        renamingPlaylist = id
    }
    /// Bumped to move keyboard focus to the search field.
    var searchFocusRequest = 0
    /// Bumped to scroll the song lists to the playing song. Use `requestReveal()`.
    private(set) var revealCurrentRequest = 0
    /// When the last reveal was asked for. A screen that opens because of it (Show Playing Song
    /// switches to Folders) shows the song too; opening that screen again later doesn't.
    @ObservationIgnored private var revealRequestedAt = Date.distantPast
    var revealIsFresh: Bool { Date().timeIntervalSince(revealRequestedAt) < 2 }

    func requestReveal() {
        revealRequestedAt = Date()
        revealCurrentRequest += 1
    }
    /// Bumped by File → New Playlist (⌘N).
    var newPlaylistRequest = 0
    /// Bumped by Save in Up Next and by Playback → Save Up Next as Playlist: RootView asks
    /// for the name.
    var saveUpNextRequest = 0
    /// The song Get Info was asked for. RootView shows its sheet.
    var infoTrack: Track?
    /// How a playlist import or export went. RootView shows it.
    var importReport: ImportReport?
    /// A folder to open in Folders (from Home's "Jump back in").
    var folderToOpen: String?
    /// An album to open in Albums, and an artist to open in Artists (from Now Playing and menus).
    var albumToOpen: String?
    var artistToOpen: String?

    /// The pages open in Folders, Albums and Artists. They live here and not in those views:
    /// the first time a section opens, SwiftUI can make its view twice and drop the first one,
    /// and a page opened from a link went with it (its album and folder clicks did nothing).
    /// All three are strings: an artist page is the artist's id, an album opened from it
    /// "album:" and the album's id.
    var folderPages: [String] = []
    var albumPages: [String] = []
    var artistPages: [String] = []

    var hasOpenPages: Bool {
        !folderPages.isEmpty || !albumPages.isEmpty || !artistPages.isEmpty
    }

    /// Back to the top of every section. A search does this before its results take the
    /// section's place, or an open page stays on top of them.
    func closePages() {
        folderPages = []
        albumPages = []
        artistPages = []
    }

    func open(album id: String) {
        endSearch()
        albumToOpen = id
        sidebar = .albums
    }

    func open(artist id: String) {
        endSearch()
        artistToOpen = id
        sidebar = .artists
    }

    func open(folder path: String) {
        endSearch()
        folderToOpen = path
        sidebar = .folders
    }
}

/// Owns the library, the player and the system hooks for the app's lifetime.
@Observable
final class AppModel {
    /// The one instance. The app delegate starts it at launch, so the library and
    /// the player work even while no window is open.
    static let shared = AppModel()

    let library = LibraryModel()
    let player: PlayerController
    let ui = UIState()
    let settings = AppSettings.shared
    let theme = ThemeModel()
    let history = ListeningHistory()
    let playlists = PlaylistModel()
    let gainScan = ReplayGainScan()
    let favorites = FavoritesModel()
    let lyrics = LyricsStore()
    let sleepTimer: SleepTimer
    let updates = Updates()
    @ObservationIgnored private var widget: WidgetBridge?
    @ObservationIgnored private var nowPlaying: NowPlayingBridge?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var collectedURLs: [URL] = []
    @ObservationIgnored private var collectTimer: Timer?
    /// Ids for songs that aren't in the library: -1, -2 and so on (Track.isInLibrary).
    @ObservationIgnored private var lastOutsideID: Int64 = 0

    init() {
        let player = PlayerController()
        self.player = player
        sleepTimer = SleepTimer(player: player)
    }

    /// Starts everything once. Later calls wait until that first start has finished, so a
    /// widget button that started FlacDeck plays from the restored queue.
    func start() async {
        if let startTask {
            await startTask.value
            return
        }
        let task = Task { await startUp() }
        startTask = task
        await task.value
    }

    private func startUp() async {
        let bridge = NowPlayingBridge(player: player)
        nowPlaying = bridge
        player.nowPlaying = bridge
        settings.applyAppearance()
        lyrics.settings = settings
        player.history = history
        let widgetBridge = WidgetBridge(player: player, settings: settings, theme: theme, playlists: playlists, library: library)
        widget = widgetBridge
        player.onTrackChange = { [weak self] track in
            guard let self else { return }
            theme.update(for: track)
            lyrics.show(track)
        }
        player.onStateChange = { [weak widgetBridge] in
            widgetBridge?.playerChanged()
        }
        // The widget follows the look too: window style, light or dark, the song's color.
        settings.onLookChange = { [weak widgetBridge] in
            widgetBridge?.playerChanged()
        }
        theme.onTintChange = { [weak widgetBridge] in
            widgetBridge?.playerChanged()
        }
        playlists.onChange = { [weak widgetBridge] in
            widgetBridge?.playerChanged()
        }
        installKeyMonitor()
        #if DEBUG
        DebugCommands.shared.start(app: self)
        Task.detached(priority: .utility) {
            WidgetBridge.restartWidgetProcess()
        }
        #endif
        library.watchEnabled = settings.watchFolder
        player.isAvailable = { [weak library] track in
            library?.isAvailable(track) ?? true
        }
        library.onDriveEject = { [weak player] volumePath in
            player?.driveWillEject(volumePath)
        }
        player.setExclusiveMode(settings.exclusiveMode)
        player.setRateChangeSilence(settings.rateChangeSilence)
        player.setReplayGain(settings.replayGain)
        player.setEqualizer(settings.equalizer)
        player.setCrossfade(settings.crossfade)
        player.setOutput(settings.output?.uid)
        await library.start()
        history.attach(library.databaseHandle)
        playlists.attach(library.databaseHandle)
        favorites.attach(library.databaseHandle)
        player.restoreState(library: library)
        // Brings the widget up to date, even when there was no song to restore.
        widgetBridge.playerChanged()
    }

    /// Files opened from Finder arrive in pieces (see AppDelegate.application(_:open:)). They
    /// are gathered for a moment and then played together, in the order they came.
    func collectOpened(_ urls: [URL]) {
        collectedURLs += urls.filter(\.isFileURL)
        collectTimer?.invalidate()
        let timer = Timer(timeInterval: 0.15, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let urls = self.collectedURLs
                self.collectedURLs = []
                self.collectTimer = nil
                DebugLog.log("Asked to open \(urls.count == 1 ? urls[0].path(percentEncoded: false) : "\(urls.count) items")")
                self.open(files: urls)
                MainWindow.show()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        collectTimer = timer
    }

    /// Plays music opened from Finder (Open With, a double-click when FlacDeck is the default
    /// player) or dropped on a FlacDeck window or its Dock icon. The files play in the order
    /// given; a folder plays every song in it. Songs that are in the library play as those.
    /// A file that isn't in a music folder plays all the same, with its own tags and cover,
    /// and stays out of the library: no folder is added and nothing is written for it.
    func open(files urls: [URL]) {
        let urls = urls.filter(\.isFileURL)
        guard !urls.isEmpty else { return }
        let previous = openTask
        openTask = Task {
            await previous?.value
            await start()
            let files = await Task.detached(priority: .userInitiated) {
                OpenedFiles.audioFiles(in: urls)
            }.value
            guard !files.isEmpty else {
                let name = urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "these files"
                player.notice = "FlacDeck can't play \(name)"
                DebugLog.log("Open: nothing FlacDeck can play in \(urls.map(\.lastPathComponent).joined(separator: ", "))")
                return
            }
            var known: [Int: [Track]] = [:]
            var outside: [LibraryScanner.FileInfo] = []
            var outsideIndex: [Int] = []
            for (index, file) in files.enumerated() {
                let songs = library.tracks(inFile: file.path)
                if !songs.isEmpty {
                    known[index] = songs
                } else {
                    outside.append(file)
                    outsideIndex.append(index)
                }
            }
            let read = await OpenedFiles.readTracks(outside, lastID: lastOutsideID)
            lastOutsideID -= Int64(read.count)
            let readByFile = Dictionary(grouping: read, by: \.filePath)
            var tracks: [Track] = []
            var unreadable = 0
            for (index, file) in files.enumerated() {
                let songs = known[index] ?? readByFile[file.path] ?? []
                tracks += songs
                if songs.isEmpty { unreadable += 1 }
            }
            DebugLog.log("Open: \(files.count) files, \(known.count) from the library, \(outside.count) from outside it (\(tracks.count) songs), \(unreadable) unreadable")
            guard !tracks.isEmpty else {
                player.notice = files.count == 1 ? "FlacDeck can't read “\(files[0].url.lastPathComponent)”" : "FlacDeck can't read these files"
                return
            }
            player.play(tracks, startAt: 0)
        }
    }

    #if DEBUG
    /// Waits until everything asked for with open(files:) has started, for the debug commands.
    func openSettled() async {
        await openTask?.value
    }
    #endif

    func shutdown() {
        player.shutdown()
        widget?.appQuitting()
        DebugLog.log("FlacDeck quit")
    }

    /// A desktop widget button (or its message, if macOS ran it in the widget).
    func runWidgetCommand(_ command: WidgetCommand) {
        switch command {
        case .toggle: player.togglePlayPause()
        case .next: player.next()
        case .previous: player.previous()
        case .shuffle: player.toggleShuffle()
        case .repeatMode: player.cycleRepeat()
        case .seek(let fraction):
            if player.duration > 0 {
                player.seek(to: fraction * player.duration)
            }
        case .playlist(let id):
            let tracks = playlists.tracks(in: id, library: library)
            guard !tracks.isEmpty else {
                DebugLog.log("Widget: playlist \(id) has no songs to play")
                return
            }
            player.shufflePlay(tracks, context: .playlist(id))
            widget?.playlistPicked()
        }
    }

    /// Waits until the widget's files show the current song, cover included.
    func widgetSettled() async {
        await widget?.settle()
    }

    /// Space plays and pauses anywhere except while typing.
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard modifiers.isEmpty, event.keyCode == 49 else { return event }
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self else { return false }
                if let responder = event.window?.firstResponder, responder is NSText {
                    return false
                }
                self.player.togglePlayPause()
                return true
            }
            return handled ? nil : event
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// When FlacDeck started, to tell a widget button that started it from a normal launch.
    static var launchedAt = Date()
    /// When FlacDeck last came to the front, and the app that was in front before it, so a
    /// widget button that brought FlacDeck forward can give the front back.
    private(set) static var becameActiveAt: Date?
    private(set) static var previousApp: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?

    func applicationWillFinishLaunching(_ notification: Notification) {
        Self.launchedAt = Date()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await AppModel.shared.start() }
        UsageCount.start()
        let me = ProcessInfo.processInfo.processIdentifier
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { notification in
            let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                if let pid, pid != me, let app = NSRunningApplication(processIdentifier: pid) {
                    Self.previousApp = app
                }
            }
        }
        if #unavailable(macOS 15) {
            // macOS 15 and later open the library window at every launch on their own
            // (FlacDeckApp). On 14 a launch after quitting with it closed brings back no
            // window, so open it, unless a desktop widget button started FlacDeck.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if NSApplication.shared.isActive && !MainWindow.isOpen {
                    MainWindow.show()
                }
            }
        }
    }

    /// Finder asks FlacDeck to open music: Open With, a double-click when FlacDeck is the
    /// default player, files or folders dropped on the Dock icon. SwiftUI hands the first file
    /// to the library window (RootView's onOpenURL) and the others here, so both collect them.
    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return }
        AppModel.shared.collectOpened(files)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        Self.becameActiveAt = Date()
    }

    /// A click on FlacDeck in the Dock brings the window back, as usual. macOS can also send
    /// this when it runs a desktop widget button, and then the window stays as it was; any
    /// other reopen (Finder, Spotlight) shows the window a moment later.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let source = Self.appleEventSender()
        AppLog.app.notice("Reopen from \(source ?? "?", privacy: .public), windows showing \(flag)")
        DebugLog.log("Reopen from \(source ?? "?"), windows showing \(flag)")
        if source == "com.apple.dock" {
            return true
        }
        let asked = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if let button = WidgetCommandRunner.lastStarted, abs(button.timeIntervalSince(asked)) < 2 {
                AppLog.app.notice("Reopen came with a widget button; the window stays as it was")
                DebugLog.log("Reopen came with a widget button; the window stays as it was")
                return
            }
            MainWindow.show()
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.shutdown()
    }

    /// The bundle ID of the app that sent the Apple event being handled, like com.apple.dock.
    private static func appleEventSender() -> String? {
        let senderPID = AEKeyword(0x7370_6964) // 'spid', keySenderPIDAttr
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let pid = event.attributeDescriptor(forKeyword: senderPID)?.int32Value, pid > 0 else {
            return nil
        }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "pid \(pid)"
    }
}

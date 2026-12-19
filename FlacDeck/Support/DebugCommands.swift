#if DEBUG
import AVFoundation
import AppKit
import CoreAudio
import CryptoKit
import Foundation

/// Debug builds read commands from `.debug/commands.txt` in the project folder, one per line,
/// so playback can be driven and measured without clicking. Results go to the debug log.
///
///     status | devices | library | queue
///     play <file or folder path> | playall | pause | resume | toggle | next | prev | stop
///     seek <seconds> | shuffle | repeat | rescan | reveal | view home|folders|songs|now|playlist <id>
///     search <text> | bench <file> | verify <file>|all
///     theme system|light|dark | style glass|gallery|studio | glasscolor wallpaper|song | size <width> <height> | type <search text> | layout grid|list | accent silver|cover | scrolltest
///     view albums|artists | album <title> | artist <name> | volume <0-1>|mute | macvolume <0-1> | macmute on|off | pick <n> | sleep <minutes>|song|off|status
///     upnext | upnext move <from> <to> | upnext remove <index> | upnext clear | upnext add|next <title words> | shot [name]
///     lyrics [download|missing|verify|deleteall|probe <text>] | history | playlists | widget [restart|cmd <command>] | watch on|off
///     window close|status|tables|settings|sidebar|about|mini|fullscreen|drops | openurl <url> | openfiles <path>[|<path>…]
///     folders | addfolder <path> | removefolder <path> | checkfolders | exclusive on|off | mem | quit
///     silence <seconds> | appname <bundle ID or -> [pid] | fixedvolume on|off
///     searchbench <text> | recentbench | playlist pathadd <id> <path> | playlist import <file> | playlist export <id> <file> | dithertest | favorite current|<title words>|list | info current|<title words>|off | replaygain off|track|album | capture start|<file> | silent on|off | output mac|<name> | testoutput on|off | eq off|<10 gains> [<bass> <treble>] | crossfade <seconds> | gainscan [stop] | compare <file>|<reference WAV> | mouse <window title>|<x> <y> [<to x> <to y>] [double] | keys <window title>|<text> | import lyrics <title words>|<file> | import eq <file>[|<file>…]
final class DebugCommands {
    static let shared = DebugCommands()

    private weak var app: AppModel?
    private var timer: Timer?
    private let inbox = DebugLog.folder.appending(path: "commands.txt")
    private let taken = DebugLog.folder.appending(path: "commands.taken")

    func start(app: AppModel) {
        self.app = app
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.poll()
            }
        }
        DebugLog.log("Debug commands: append lines to \(inbox.path(percentEncoded: false))")
    }

    private func poll() {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: inbox.path(percentEncoded: false)) else { return }
        try? fileManager.removeItem(at: taken)
        guard (try? fileManager.moveItem(at: inbox, to: taken)) != nil,
              let text = try? String(contentsOf: taken, encoding: .utf8) else { return }
        try? fileManager.removeItem(at: taken)
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        for line in lines {
            run(line)
        }
    }

    private func run(_ line: String) {
        guard let app else { return }
        let player = app.player
        let library = app.library
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
        let command = parts[0].lowercased()
        let argument = parts.count > 1 ? parts[1] : ""
        DebugLog.log("cmd> \(line)")

        switch command {
        case "status":
            DebugLog.log("player: \(player.isPlaying ? "playing" : "paused") \(player.currentTrack?.title ?? "-") \(Format.time(player.position)) / \(Format.time(player.duration)), queue \(player.entries.count), shuffle \(player.shuffle), repeat \(player.repeatMode.title)")
            if let note = player.rateNote { DebugLog.log("rate note: \(note)") }
            player.engine.diagnostics { lines in
                for line in lines { DebugLog.log("engine: \(line)") }
            }
        case "devices":
            for line in CoreAudioHAL.describeOutputs() { DebugLog.log(line) }
        case "library":
            for line in library.summaryLines() { DebugLog.log(line) }
        case "queue":
            let current = player.currentIndex
            for (index, entry) in player.entries.prefix(40).enumerated() {
                DebugLog.log("\(index == current ? "▶︎" : " ") \(index + 1). \(entry.track.title) [\(entry.track.formatSummary)]")
            }
        case "play":
            play(path: argument)
        case "playall":
            player.play(library.tracks, startAt: 0, shuffled: false)
        case "pause":
            player.pause()
        case "resume":
            player.resume()
        case "toggle":
            player.togglePlayPause()
        case "next":
            player.next()
        case "prev":
            player.previous()
        case "stop":
            player.engine.stop()
        case "seek":
            if let seconds = Double(argument) { player.seek(to: seconds) }
        case "shuffle":
            player.toggleShuffle()
        case "repeat":
            player.cycleRepeat()
        case "rescan":
            library.rescan(reason: "debug command")
        case "reveal":
            app.ui.requestReveal()
        case "view":
            if argument.hasPrefix("playlist "), let id = Int64(argument.dropFirst("playlist ".count)) {
                app.ui.sidebar = .playlist(id)
                return
            }
            switch argument {
            case "home": app.ui.sidebar = .home
            case "songs": app.ui.sidebar = .allSongs
            case "favorites": app.ui.sidebar = .favorites
            case "albums": app.ui.sidebar = .albums
            case "artists": app.ui.sidebar = .artists
            case "now": app.ui.showNowPlaying = true
            case "playlists": app.ui.sidebar = .playlists
            default: app.ui.sidebar = .folders
            }
        case "album":
            let needle = argument.lowercased()
            if let album = library.albums.first(where: { $0.title.lowercased().contains(needle) }) {
                app.ui.open(album: album.id)
                DebugLog.log("album: \(album.title) by \(album.artist), \(album.trackIDs.count) songs, \(album.format ?? "mixed formats")")
            } else {
                DebugLog.log("album: none matches \(argument) (\(library.albums.count) albums)")
            }
        case "artist":
            let needle = argument.lowercased()
            if let artist = library.artists.first(where: { $0.name.lowercased().contains(needle) }) {
                app.ui.open(artist: artist.id)
                DebugLog.log("artist: \(artist.name), \(artist.trackIDs.count) songs, \(artist.albumIDs.count) albums")
            } else {
                DebugLog.log("artist: none matches \(argument) (\(library.artists.count) artists)")
            }
        case "accent":
            app.settings.accent = AccentStyle(rawValue: argument) ?? .silver
        case "volume":
            // volume <0 to 1> | volume mute
            if argument == "mute" {
                player.toggleMute()
            } else if let value = Double(argument) {
                player.volume = value
            }
            let output = player.outputVolume
            DebugLog.log("volume: bar \(String(format: "%.3f", player.volume)), "
                + (player.usesOutputVolume
                    ? "the Mac's volume for \(CoreAudioHAL.name(of: output.device)): \(output.level.map { String(format: "%.3f", $0) } ?? "?")\(output.isMuted ? ", muted" : "")"
                    : "FlacDeck's own (the output has no volume macOS can set)"))
        case "macvolume", "macmute":
            // macvolume <0 to 1> | macmute on|off: the Mac's volume changed outside FlacDeck,
            // like the volume keys. The bar should follow.
            if command == "macvolume", let value = Double(argument) {
                player.outputVolume.changeFromOutsideForDebug(level: value)
            } else if command == "macmute" {
                player.outputVolume.changeFromOutsideForDebug(muted: argument != "off")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                DebugLog.log("\(command): bar now \(String(format: "%.3f", player.volume)), Mac \(player.outputVolume.level.map { String(format: "%.3f", $0) } ?? "?")\(player.outputVolume.isMuted ? ", muted" : "")")
            }
        case "pick":
            // pick <n>: like selecting the first n songs of All Songs and pressing Play.
            let count = Int(argument) ?? 4
            let chosen = Set(library.tracks.prefix(count).map(\.id))
            player.play(library.tracks, chosen: { chosen.contains($0.id) }, context: .allSongs)
            DebugLog.log("pick: queue of \(player.entries.count), playing \(player.currentTrack?.title ?? "nothing")")
        case "sleep":
            switch argument {
            case "off": app.sleepTimer.cancel()
            case "song": app.sleepTimer.start(.endOfSong)
            case "status": DebugLog.log("sleep status: \(app.sleepTimer.debugStatus)")
            default:
                if let minutes = Double(argument) {
                    // Fractions for testing: "sleep 0.25" is 15 seconds.
                    app.sleepTimer.start(.minutes(max(Int(minutes.rounded(.up)), 1)))
                    if minutes < 1 {
                        app.sleepTimer.debugShorten(to: minutes * 60)
                    }
                }
            }
            DebugLog.log("sleep: \(app.sleepTimer.summary ?? "off")")
        case "upnext":
            let words = argument.split(separator: " ").map(String.init)
            switch words.first ?? "" {
            case "move" where words.count == 3:
                if let from = Int(words[1]), let to = Int(words[2]) {
                    player.moveUpNext(fromOffsets: IndexSet(integer: from), toOffset: to)
                }
            case "remove" where words.count == 2:
                if let index = Int(words[1]), player.upNext.indices.contains(index) {
                    player.removeFromUpNext([player.upNext[index].id])
                }
            case "clear":
                player.clearUpNext()
            case "add", "next":
                // upnext add <words of a title> | upnext next <words of a title>: like Add to
                // Queue and Play Next on the first song whose title has those words.
                let terms = TextFilter.terms(words.dropFirst().joined(separator: " "))
                if let track = library.tracks.first(where: { TextFilter.matches($0.title, terms) }) {
                    if words[0] == "add" {
                        player.addToQueue([track])
                    } else {
                        player.playNext([track])
                    }
                    DebugLog.log("upnext \(words[0]): \(track.title)")
                } else {
                    DebugLog.log("upnext: no song matches")
                }
            default:
                break
            }
            let titles = player.upNext.prefix(8).enumerated().map { "\($0.offset). \($0.element.track.title)" }
            DebugLog.log("upnext (\(player.upNext.count)): " + titles.joined(separator: " | "))
        case "shot":
            Self.snapshotWindows(name: argument.isEmpty ? "shot" : argument)
        case "realshot":
            // realshot [name]: FlacDeck's own windows as the screen shows them, Liquid Glass included.
            Self.photographWindows(name: argument.isEmpty ? "real" : argument)
        case "theme":
            app.settings.appearance = AppearanceMode(rawValue: argument) ?? .system
        case "style":
            app.settings.windowStyle = WindowStyle(saved: argument) ?? .glass
        case "glasscolor":
            app.settings.glassColor = GlassColor(rawValue: argument) ?? .wallpaper
        case "plainglass":
            // plainglass on|off: Liquid Glass drawn as plain panels, which `shot` can show.
            GlassDebug.shared.drawsPlain = argument == "on"
        case "type":
            // type <text>: what's in the search field.
            app.ui.searchText = argument
        case "size":
            // size <width> <height>: the main window.
            let numbers = argument.split(separator: " ").compactMap { Double($0) }
            if numbers.count == 2 {
                MainWindow.resizeForDebug(to: NSSize(width: numbers[0], height: numbers[1]))
            }
        case "layout":
            // layout [folders|albums|artists|playlists] grid|list
            let words = argument.split(separator: " ").map(String.init)
            app.settings.setLayout(PageLayout(rawValue: words.last ?? "") ?? .grid, of: LayoutPage(rawValue: words.first ?? "") ?? .folders)
        case "scrolltest":
            NotificationCenter.default.post(name: .flacDeckScrollTest, object: nil)
        case "lyrics" where argument == "download":
            app.lyrics.downloadAll(library.tracks)
        case "lyrics" where argument.hasPrefix("probe "):
            // lyrics probe <text>: what lrclib.net's free-text search returns for <text>.
            let query = String(argument.dropFirst("probe ".count))
            Task {
                let records = await LRCLib.search(query: query) ?? []
                DebugLog.log("probe \(query): \(records.count) results")
                for record in records.prefix(20) {
                    let kind = record.syncedLyrics?.isEmpty == false ? "synced" : (record.plainLyrics?.isEmpty == false ? "plain" : (record.instrumental == true ? "instrumental" : "empty"))
                    DebugLog.log("  \(record.trackName ?? "?") | \(record.artistName ?? "?") | \(record.albumName ?? "?") | \(Format.time(record.duration ?? 0)) | \(kind)")
                }
            }
        case "lyrics" where argument == "verify":
            // Saved lrclib.net lyrics that never sing a word of their song's title: worth a look.
            let tracks = library.tracks
            Task.detached {
                var odd = 0, checked = 0
                for track in tracks {
                    guard let lyrics = LyricsCache.read(track.path)?.lyrics, lyrics.source.hasPrefix("lrclib"), !lyrics.instrumental else { continue }
                    checked += 1
                    let title = LRCLib.titleVariants(track.title).last ?? track.title
                    if !LRCLib.mentionsTitle(lyrics, title: title) {
                        odd += 1
                        DebugLog.log("  title not sung: \(track.title) | \(track.displayArtist) | \(lyrics.source)")
                    }
                }
                DebugLog.log("lyrics verify: \(checked) from lrclib.net, \(odd) never sing a title word")
            }
        case "lyrics" where argument == "deleteall":
            app.lyrics.deleteAllSaved()
            app.lyrics.show(player.currentTrack)
        case "lyrics" where argument == "missing":
            DebugLog.log("lyrics missing: \(app.lyrics.missingTracks.count)")
            for track in app.lyrics.missingTracks {
                DebugLog.log("  \(track.title) | \(track.displayArtist) | \(track.album) | \(Format.time(track.duration))")
            }
        case "widget" where argument.hasPrefix("run "):
            // Like a widget button: widget run toggle|next|shuffle|repeat|seek:0.5|playlist:<id>
            if let widgetCommand = WidgetCommand(message: String(argument.dropFirst("run ".count))) {
                Task { await WidgetCommandRunner.run(widgetCommand) }
            } else {
                DebugLog.log("widget: unknown command")
            }
        case "widget" where argument.hasPrefix("cmd "):
            // widget cmd toggle|next|previous|shuffle|repeat|seek:0.5|playlist:<id>
            if let widgetCommand = WidgetCommand(message: String(argument.dropFirst("cmd ".count))) {
                app.runWidgetCommand(widgetCommand)
            } else {
                DebugLog.log("widget: unknown command")
            }
        case "widget" where argument == "restart":
            Task.detached(priority: .utility) {
                WidgetBridge.restartWidgetProcess()
            }
        case "widget":
            let file = WidgetBridge.folder.appending(path: "now-playing.json")
            DebugLog.log("widget: \((try? String(contentsOf: file, encoding: .utf8)) ?? "no file")")
        case "window":
            // window close | window status | window tables | window settings | window sidebar | window about | window mini
            if argument == "close" {
                MainWindow.closeForDebug()
            }
            if argument == "mini" {
                MainWindow.openMiniForDebug()
            }
            if argument == "fullscreen" {
                // In or out of full screen, like the green button.
                MainWindow.toggleFullScreenForDebug()
            }
            if argument == "drops" {
                // Which windows take files dragged from Finder (MusicDrop). SwiftUI puts a
                // view of its own in the window for a drop destination, registered for any item.
                func hasDropView(_ view: NSView) -> Bool {
                    let isDropView = String(describing: type(of: view)).contains("DraggingDestination")
                        && view.registeredDraggedTypes.contains { $0.rawValue == "public.item" || $0.rawValue == "public.file-url" }
                    return isDropView || view.subviews.contains(where: hasDropView)
                }
                for window in NSApplication.shared.windows where window.isVisible {
                    let takes = (window.contentView?.superview ?? window.contentView).map(hasDropView) ?? false
                    DebugLog.log("window drops: “\(window.title)” \(takes ? "has a drop destination for dragged files" : "has no drop destination")")
                }
            }
            if argument == "settings", let appMenu = NSApplication.shared.mainMenu?.items.first?.submenu,
               let index = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," }) {
                // The same menu item as ⌘,
                appMenu.performActionForItem(at: index)
            }
            if argument == "sidebar" {
                Self.snapshotTableRows()
            }
            if argument == "about" {
                PlaybackCommands.showAbout()
            }
            if argument == "tables" {
                // The tables and lists in each window, with their row counts (the sidebar is one).
                for window in NSApplication.shared.windows where window.isVisible {
                    var tables: [NSTableView] = []
                    func collect(_ view: NSView) {
                        if let table = view as? NSTableView { tables.append(table) }
                        view.subviews.forEach(collect)
                    }
                    if let root = window.contentView?.superview ?? window.contentView { collect(root) }
                    for table in tables {
                        let frame = table.convert(table.bounds, to: nil)
                        DebugLog.log("window \(window.title): \(type(of: table)) rows \(table.numberOfRows), at x \(Int(frame.minX)) w \(Int(frame.width)) h \(Int(frame.height)), hidden \(table.isHiddenOrHasHiddenAncestor)")
                    }
                }
            }
            DebugLog.log("window: open \(MainWindow.isOpen), FlacDeck active \(NSApplication.shared.isActive)")
        case "openfiles":
            // openfiles <path>[|<path>…]: what a drop on the window does with these files or
            // folders. (Finder's Open With is tested for real: open -a FlacDeck.app <file>.)
            let urls = argument.split(separator: "|").map { URL(fileURLWithPath: String($0).trimmingCharacters(in: .whitespaces)) }
            app.open(files: urls)
            Task {
                await app.openSettled()
                DebugLog.log("openfiles: queue of \(player.entries.count): " + player.entries.prefix(12).map { "\($0.track.title)\($0.track.isInLibrary ? "" : " (outside the library)")" }.joined(separator: ", "))
            }
        case "openurl":
            // openurl flacdeck://open: macOS hands the URL to FlacDeck, like a widget click.
            if let url = URL(string: argument) {
                NSWorkspace.shared.open(url)
                DebugLog.log("openurl: asked macOS to open \(url.absoluteString)")
            }
        case "watch":
            app.settings.watchFolder = argument != "off"
            library.setWatching(argument != "off")
            DebugLog.log("watching: \(library.isWatching)")
        case "lyrics":
            switch app.lyrics.state {
            case .found(let lyrics):
                DebugLog.log("lyrics: \(lyrics.synced ? "synced" : "plain"), \(lyrics.lines.count) lines from \(lyrics.source); first: \(lyrics.lines.first?.text ?? "")")
            case .missing:
                DebugLog.log("lyrics: none found")
            case .loading, .idle:
                DebugLog.log("lyrics: \(app.lyrics.state == .loading ? "loading" : "idle")")
            }
        case "history":
            let summary = app.history.summary
            DebugLog.log("history: \(summary.totalPlays) plays, week \(Int(summary.weekSeconds)) s / \(summary.weekPlays) plays, recent \(summary.recent.count), contexts \(summary.contexts.map(\.context.key).joined(separator: ", "))")
        case "info":
            // info current|<title words>|off: opens Get Info, and logs what's in it.
            app.ui.infoTrack = argument == "current" ? player.currentTrack : (argument == "off" ? nil : library.search(argument).first)
            if let track = app.ui.infoTrack {
                Task {
                    let info = await SongInfo.load(track)
                    for line in info.file { DebugLog.log("info file: \(line.name): \(line.value)") }
                    for line in info.tags { DebugLog.log("info tag: \(line.name): \(line.value.prefix(120))") }
                }
            }
        case "favorite":
            // favorite current: like a click on the heart. favorite <title words>: the same for
            // the first song with those words. favorite list: only logs them.
            let target = argument == "current" ? player.currentTrack : (argument == "list" ? nil : library.search(argument).first)
            if let target {
                app.favorites.toggle(target)
            }
            DebugLog.log("favorites: " + app.favorites.tracks(library: library).map(\.title).joined(separator: ", ") + " (\(app.favorites.paths.count) saved)")
        case "playlists":
            for playlist in app.playlists.playlists {
                DebugLog.log("playlist \(playlist.id): \(playlist.name), \(app.playlists.paths(in: playlist.id).count) songs: "
                    + app.playlists.tracks(in: playlist.id, library: library).prefix(8).map(\.title).joined(separator: ", "))
            }
        case "playlist":
            // playlist new <name> | add <id> <count> | delete <id> | play <id>
            let words = argument.split(separator: " ", maxSplits: 2).map(String.init)
            guard let action = words.first else { return }
            let id = words.count > 1 ? Int64(words[1]) : nil
            switch action {
            case "new":
                let made = app.playlists.create(named: words.dropFirst().joined(separator: " "))
                DebugLog.log("playlist made: \(made.map(String.init) ?? "failed")")
            case "add":
                if let id, words.count > 2, let count = Int(words[2]) {
                    app.playlists.add(paths: library.tracks.shuffled().prefix(count).map(\.path), to: id)
                    DebugLog.log("playlist \(id) now has \(app.playlists.paths(in: id).count) songs")
                }
            case "delete":
                if let id {
                    app.playlists.delete(id)
                    DebugLog.log("playlist \(id) deleted")
                }
            case "play":
                if let id {
                    player.play(app.playlists.tracks(in: id, library: library), startAt: 0, shuffled: false, context: .playlist(id))
                }
            case "import":
                // playlist import <file>: like picking the file in Import Playlist.
                app.importPlaylists(from: [URL(fileURLWithPath: words.dropFirst().joined(separator: " "))])
                DebugLog.log("playlist import: \(app.ui.importReport.map { "\($0.title) | \($0.message)" } ?? "no message")")
            case "export":
                // playlist export <id> <file>
                if let id, words.count > 2 {
                    do {
                        try app.exportPlaylist(id, to: URL(fileURLWithPath: words[2]))
                    } catch {
                        DebugLog.log("playlist export failed: \(error)")
                    }
                }
            case "pathadd":
                if let id, words.count > 2 {
                    app.playlists.add(paths: [words[2]], to: id)
                    DebugLog.log("playlist \(id): added \(words[2])")
                }
            default:
                DebugLog.log("playlist: unknown action \(action)")
            }
        case "folders":
            for folder in library.musicFolders {
                DebugLog.log("music folder \(folder.name): \(folder.path), \(folder.state), \(folder.songCount) songs")
            }
            DebugLog.log("folders: \(library.tracks.count) songs shown, unavailable: \(library.unavailablePrefixes), scanning \(library.isScanning), watching \(library.isWatching)")
        case "addfolder":
            // The same as picking the folder in Settings → Library → Add Folder…
            library.addChosenFolders([AppPaths.normalized(URL(fileURLWithPath: argument, isDirectory: true))])
        case "removefolder":
            library.removeFolder(AppPaths.normalized(URL(fileURLWithPath: argument, isDirectory: true)))
        case "appname":
            // appname <bundle ID> [pid]: the name FlacDeck shows for an app playing through the output.
            let parts = argument.split(separator: " ")
            let pid = parts.count > 1 ? pid_t(parts[1]) ?? -1 : -1
            let bundleID = parts.first.map(String.init) ?? ""
            DebugLog.log("appname \(argument): \(CoreAudioHAL.appName(pid: pid, bundleID: bundleID == "-" ? nil : bundleID) ?? "nil")")
        case "output":
            // output mac|<part of a name>: the output picker.
            let choice = argument == "mac" ? nil : player.outputs.first { $0.name.localizedCaseInsensitiveContains(argument) }
            app.settings.output = choice
            player.setOutput(choice?.uid)
            DebugLog.log("output: \(choice?.name ?? "the Mac's"), choices: \(player.outputs.map(\.name).joined(separator: " | ")), Mac: \(player.macOutputName)")
        case "eq":
            // eq off | eq <10 gains in dB> [<bass> <treble>]
            let bands = argument.split(separator: " ").compactMap { Double($0) }
            var settings = app.settings.equalizer
            settings.isOn = bands.count == 10 || bands.count == 12
            if settings.isOn {
                settings.bands = Array(bands.prefix(10))
                settings.bass = bands.count == 12 ? bands[10] : 0
                settings.treble = bands.count == 12 ? bands[11] : 0
            }
            app.settings.equalizer = settings
            player.setEqualizer(settings)
        case "import":
            // import lyrics <title words>|<file>, or import eq <file>[|<file>…]: like picking them in the panel.
            if argument.hasPrefix("eq ") {
                let files = argument.dropFirst(3).split(separator: "|").map { URL(fileURLWithPath: String($0)) }
                let (note, only) = app.settings.importEqualizerPresets(from: files)
                DebugLog.log("import eq: \(note) applies \(only?.name ?? "none"); own \(app.settings.equalizerPresets.map(\.name))")
            } else if argument.hasPrefix("lyrics ") {
                let parts = argument.dropFirst(7).split(separator: "|", maxSplits: 1).map(String.init)
                if parts.count == 2, let track = library.search(parts[0]).first {
                    app.ui.importReport = nil
                    app.importLyrics(from: URL(fileURLWithPath: parts[1]), for: track)
                    DebugLog.log("import lyrics: \(app.ui.importReport.map { "\($0.title) | \($0.message)" } ?? "no message")")
                }
            }
        case "mouse":
            // mouse <window title>|<x> <y> [<to x> <to y>] [double]: a click or drag in one of this
            // copy's windows, in points from the top left. The real pointer doesn't move.
            let parts = argument.split(separator: "|", maxSplits: 1).map(String.init)
            if parts.count == 2 { Self.mouse(in: parts[0], parts[1].split(separator: " ").map(String.init)) }
        case "keys":
            // keys <window title>|<text>: types into that window, or the sheet or popover on it. Ends with Return.
            let parts = argument.split(separator: "|", maxSplits: 1).map(String.init)
            if parts.count == 2, let window = NSApplication.shared.windows.first(where: { $0.title == parts[0] && $0.isVisible }) {
                let target = window.attachedSheet ?? window.childWindows?.first ?? window
                for character in parts[1] + "\r" {
                    for type in [NSEvent.EventType.keyDown, .keyUp] {
                        if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                        windowNumber: target.windowNumber, context: nil, characters: String(character),
                                                        charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: character == "\r" ? 36 : 0) {
                            NSApplication.shared.postEvent(event, atStart: false)
                        }
                    }
                }
                DebugLog.log("keys: sent to \(target === window ? "the window" : "its sheet or popover"); own presets \(app.settings.equalizerPresets.map(\.name))")
            }
        case "testoutput":
            // testoutput on|off: a private output only FlacDeck sees, made from the first output
            // that isn't built in. Off is like unplugging it.
            if argument == "on" {
                guard let part = CoreAudioHAL.outputDevices().first(where: { !CoreAudioHAL.isBuiltIn($0) }).flatMap({ CoreAudioHAL.uid(of: $0) }) else {
                    DebugLog.log("testoutput: no output to make it from")
                    break
                }
                let description: [String: Any] = [
                    kAudioAggregateDeviceNameKey: "Test DAC", kAudioAggregateDeviceUIDKey: "FlacDeckTestDAC",
                    kAudioAggregateDeviceIsPrivateKey: 1, kAudioAggregateDeviceMainSubDeviceKey: part,
                    kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: part]],
                ]
                var device: AudioDeviceID = 0
                let status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &device)
                DebugLog.log("testoutput: made \(device) (\(status))")
            } else if let device = CoreAudioHAL.device(forUID: "FlacDeckTestDAC") {
                DebugLog.log("testoutput: removed (\(AudioHardwareDestroyAggregateDevice(device)))")
            }
        case "replaygain":
            let mode = ReplayGainMode(rawValue: argument) ?? .off
            app.settings.replayGain = mode
            player.setReplayGain(mode)
        case "silent":
            DebugCapture.shared.setSilent(argument == "on")
            DebugLog.log("silent: \(argument == "on")")
        case "capture":
            // capture start, then capture <file>: what FlacDeck sent to the output in between, as raw stereo floats.
            if argument == "start" {
                DebugCapture.shared.start()
            } else {
                DebugLog.log("capture: \(DebugCapture.shared.stop(writingTo: argument)) frames")
            }
        case "dithertest":
            Self.ditherTest()
        case "checkfolders":
            library.refreshStates(reason: "debug command")
        case "exclusive":
            app.settings.exclusiveMode = argument != "off"
            player.setExclusiveMode(argument != "off")
            DebugLog.log("exclusive mode: \(argument != "off")")
        case "fixedvolume":
            // fixedvolume on|off: act as if the output had no volume macOS can set.
            player.outputVolume.actsFixedForDebug = argument == "on"
            DebugLog.log("fixedvolume: \(argument), bar \(String(format: "%.3f", player.volume)), "
                + (player.usesOutputVolume ? "the Mac's volume" : "FlacDeck's own"))
        case "silence":
            // silence <seconds>: Settings → Sound → Silence after a rate change (0 is off).
            let seconds = Double(argument) ?? 0
            app.settings.rateChangeSilence = seconds
            player.setRateChangeSilence(seconds)
            DebugLog.log("silence after a rate change: \(seconds) s")
        case "compare":
            // compare <file>|<reference WAV>: decodes both and compares them, also after seeks.
            let paths = argument.split(separator: "|").map(String.init)
            if paths.count == 2 { Self.compare(paths[0], with: paths[1]) }
        case "gainscan":
            argument == "stop" ? app.gainScan.stop() : app.gainScan.start(library: library)
        case "crossfade":
            // crossfade <seconds>: Settings → Playback → Crossfade (0 is off).
            app.settings.crossfade = Double(argument) ?? 0
            player.setCrossfade(app.settings.crossfade)
        case "mem":
            DebugLog.log("memory: \(Self.footprintMB()) MB footprint, \(library.tracks.count) songs shown")
        case "searchbench":
            let started = Date()
            var count = 0
            for _ in 0..<10 {
                count = library.search(argument).count
            }
            DebugLog.log("searchbench “\(argument)”: \(count) results, \(Int(Date().timeIntervalSince(started) * 100)) ms per search")
        case "recentbench":
            let started = Date()
            Task {
                let recent = await library.recentlyAdded(limit: 8)
                DebugLog.log("recentbench: \(recent.count) songs in \(Int(Date().timeIntervalSince(started) * 1000)) ms: " + recent.prefix(3).map(\.title).joined(separator: " | "))
            }
        case "quit":
            NSApplication.shared.terminate(nil)
        case "search":
            let results = library.search(argument)
            DebugLog.log("search “\(argument)”: \(results.count) results: " + results.prefix(8).map(\.title).joined(separator: " | "))
        case "bench":
            Self.bench(path: argument)
        case "verify":
            let paths = argument == "all" ? library.tracks.filter { $0.codec == "FLAC" }.map(\.path) : [argument]
            Self.verify(paths: paths)
        default:
            DebugLog.log("unknown command: \(command)")
        }
    }

    /// `shot` leaves out the sidebar's rows, so this draws each list's rows one under the
    /// other into .debug/shots/rows-<n>.png, on gray.
    private static func snapshotTableRows() {
        let folder = DebugLog.folder.appending(path: "shots", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var tables: [NSTableView] = []
        func collect(_ view: NSView) {
            if let table = view as? NSTableView { tables.append(table) }
            view.subviews.forEach(collect)
        }
        for window in NSApplication.shared.windows where window.isVisible {
            if let root = window.contentView?.superview ?? window.contentView { collect(root) }
        }
        for (number, table) in tables.enumerated() {
            var rows: [NSBitmapImageRep] = []
            for row in 0..<table.numberOfRows {
                guard let rowView = table.rowView(atRow: row, makeIfNecessary: false),
                      let rep = rowView.bitmapImageRepForCachingDisplay(in: rowView.bounds) else { continue }
                rowView.cacheDisplay(in: rowView.bounds, to: rep)
                rows.append(rep)
            }
            let width = rows.map(\.pixelsWide).max() ?? 0
            let height = rows.reduce(0) { $0 + $1.pixelsHigh }
            guard width > 0, height > 0,
                  let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let context = NSGraphicsContext(bitmapImageRep: canvas) else { continue }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            NSColor(white: 0.25, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: width, height: height).fill()
            var top = height
            for rep in rows {
                top -= rep.pixelsHigh
                rep.draw(in: NSRect(x: 0, y: top, width: rep.pixelsWide, height: rep.pixelsHigh), from: .zero,
                         operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
            }
            NSGraphicsContext.restoreGraphicsState()
            let url = folder.appending(path: "rows-\(number).png")
            if let data = canvas.representation(using: .png, properties: [:]) {
                try? data.write(to: url)
                DebugLog.log("shot: \(url.lastPathComponent), \(rows.count) rows")
            }
        }
    }

    /// Saves each visible window as a PNG in .debug/shots, as AppKit draws it (Liquid Glass
    /// and other effects behind the window don't show).
    /// dithertest: runs the volume code (RenderContext.applyVolume) on a very quiet tone, away
    /// from the audio thread, and logs what comes out: at 100% the same samples, below that
    /// whole steps of the output's bit depth, with an error that is noise and not distortion.
    private static func ditherTest() {
        let period = 100, periods = 4_000, frames = period * periods, buffer = 500
        let volume: Float = 0.3
        // A 441 Hz tone as a 16-bit file would hold it, 13.3 steps high: 4 steps after the volume.
        let input: [Float] = (0..<frames).map { index in
            Float((13.33 * sin(2 * Double.pi * Double(index % period) / Double(period))).rounded() / 32768)
        }
        func run(bits: Int, volume: Float, gain: [Float]? = nil) -> [Float] {
            let context = RenderContext(ring: PCMRingBuffer(capacity: 4096), sampleRate: 44100)
            context.setOutputBits(bits)
            var left = input, right = input
            left.withUnsafeMutableBufferPointer { l in
                right.withUnsafeMutableBufferPointer { r in
                    var done = 0
                    while done < frames {
                        context.applyVolume(volume, gains: gain, gainCount: gain == nil ? 0 : buffer, left: l.baseAddress! + done, right: r.baseAddress! + done, frameCount: buffer)
                        done += buffer
                    }
                }
            }
            return left
        }
        /// Past the first buffer (the ramp from 100%): the error in steps of `bits`, and how far
        /// the average of all periods is from the true turned-down tone (what's left is distortion).
        func report(_ name: String, _ output: [Float], bits: Int, rounded: Bool) {
            let steps = Double(1 << (bits - 1))
            var sum = 0.0, squares = 0.0, worst = 0.0, offGrid = 0, count = 0.0
            var average = [Double](repeating: 0, count: period)
            for index in buffer..<frames {
                var value = Double(output[index]) * steps
                if rounded { value = value.rounded() }     // what an output does with extra bits
                if value != value.rounded() { offGrid += 1 }
                let error = value - Double(input[index]) * Double(volume) * steps
                sum += error; squares += error * error; worst = max(worst, abs(error)); count += 1
                average[index % period] += value
            }
            var residual = 0.0
            let perSlot = Double(frames - buffer) / Double(period)
            for slot in 0..<period {
                let error = average[slot] / perSlot - Double(input[slot]) * Double(volume) * steps
                residual += error * error
            }
            DebugLog.log(String(format: "dithertest %@: %d samples off the %d-bit steps, error mean %.4f, variance %.4f, largest %.3f steps, distortion left after averaging %.4f steps RMS",
                                name, offGrid, bits, sum / count, squares / count - (sum / count) * (sum / count), worst, (residual / Double(period)).squareRoot()))
        }
        let untouched = run(bits: 16, volume: 1)
        DebugLog.log("dithertest 100%: \(untouched == input ? "every sample identical to the file" : "SAMPLES CHANGED")")
        report("30% on a 16-bit output, dithered", run(bits: 16, volume: volume), bits: 16, rounded: false)
        report("30% on a 16-bit output, no dither (as before)", run(bits: 0, volume: volume), bits: 16, rounded: true)
        report("30% on a 24-bit output, dithered", run(bits: 24, volume: volume), bits: 24, rounded: false)
        report("30% on a 24-bit output, no dither (as before)", run(bits: 0, volume: volume), bits: 24, rounded: true)
        let wide = run(bits: 32, volume: volume)
        let plain = input.map { $0 * volume }
        DebugLog.log("dithertest 30% on a 32-bit output: \(Array(wide[buffer...]) == Array(plain[buffer...]) ? "plain volume, no dither" : "DIFFERS from the plain volume")")
        // ReplayGain: a gain of 0.3 at 100% volume, and the same split into volume 0.6 × gain 0.5.
        let gained = [Float](repeating: volume, count: buffer)
        report("ReplayGain at 30% on a 16-bit output, dithered", run(bits: 16, volume: 1, gain: gained), bits: 16, rounded: false)
        report("ReplayGain at 30% on a 24-bit output, dithered", run(bits: 24, volume: 1, gain: gained), bits: 24, rounded: false)
        report("volume 60% × ReplayGain at 50%, 16-bit, dithered", run(bits: 16, volume: 0.6, gain: [Float](repeating: 0.5, count: buffer)), bits: 16, rounded: false)
        let half = buffer / 2
        let joined = run(bits: 16, volume: 1, gain: (0..<buffer).map { $0 < half ? 1 : 0.5 })
        let untagged = joined.indices.filter { $0 % buffer < half }
        DebugLog.log("dithertest a song without tags next to one with: \(untagged.allSatisfy { joined[$0] == input[$0] } ? "its samples identical to the file" : "SAMPLES CHANGED")")
        let muted = run(bits: 16, volume: 0)
        DebugLog.log("dithertest muted: \(muted[buffer...].allSatisfy { $0 == 0 } ? "silence stays silence" : "NOISE WHILE MUTED")")
    }

    private static func mouse(in title: String, _ words: [String]) {
        let numbers = words.compactMap { Double($0) }
        guard let window = NSApplication.shared.windows.first(where: { $0.title == title && $0.isVisible }), let frame = window.contentView?.superview?.bounds, numbers.count >= 2 else {
            DebugLog.log("mouse: no visible window \(title) (\(NSApplication.shared.windows.filter(\.isVisible).map(\.title)))")
            return
        }
        let start = CGPoint(x: numbers[0], y: frame.height - numbers[1])
        let end = numbers.count >= 4 ? CGPoint(x: numbers[2], y: frame.height - numbers[3]) : start
        func send(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int) {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1) else { return }
            // Through the queue, so controls that track the mouse themselves see the rest of it.
            NSApplication.shared.postEvent(event, atStart: false)
        }
        // A click in a window that isn't in front only brings it there.
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            for click in 1...(words.contains("double") ? 2 : 1) {
                send(.leftMouseDown, start, clicks: click)
                try? await Task.sleep(for: .milliseconds(30))
                if end != start {
                    for step in 1...10 {
                        let part = CGFloat(step) / 10
                        send(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part), clicks: click)
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                }
                send(.leftMouseUp, end, clicks: click)
                try? await Task.sleep(for: .milliseconds(60))
            }
            try? await Task.sleep(for: .milliseconds(350))
            let equalizer = DebugCommands.shared.app?.settings.equalizer
            DebugLog.log("mouse: done in \(title), app active \(NSApplication.shared.isActive), key window \(window.isKeyWindow); equalizer \(equalizer?.isOn == true ? "on" : "off") \(equalizer?.gains ?? [])")
        }
    }

    /// Asks the window server for FlacDeck's own windows, so materials come out right (an app may
    /// do that with its own windows without any permission). The function is hidden from Swift.
    private static func photographWindows(name: String) {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        let folder = DebugLog.folder.appending(path: "shots", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for window in NSApplication.shared.windows where window.isVisible && window.frame.width > 100 {
            // 8: only this window. 1: without its shadow.
            guard let image = capture(.null, 8, UInt32(window.windowNumber), 1)?.takeRetainedValue(),
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { continue }
            let title = window.title.isEmpty ? "window\(window.windowNumber)" : window.title
            let url = folder.appending(path: "\(name)-\(title.replacingOccurrences(of: "/", with: "-")).png")
            try? data.write(to: url)
            DebugLog.log("realshot: \(url.lastPathComponent) \(image.width)x\(image.height)")
        }
    }

    private static func snapshotWindows(name: String) {
        let folder = DebugLog.folder.appending(path: "shots", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for window in NSApplication.shared.windows where window.isVisible {
            guard let view = window.contentView?.superview ?? window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            let title = window.title.isEmpty ? "window\(window.windowNumber)" : window.title
            let safe = title.replacingOccurrences(of: "/", with: "-")
            let url = folder.appending(path: "\(name)-\(safe).png")
            if let data = rep.representation(using: .png, properties: [:]) {
                try? data.write(to: url)
                DebugLog.log("shot: \(url.lastPathComponent) \(Int(view.bounds.width))x\(Int(view.bounds.height))")
            }
        }
    }

    private func play(path: String) {
        guard let app else { return }
        let library = app.library
        let normalized = AppPaths.normalized(URL(fileURLWithPath: path))
        if let folder = library.folder(at: normalized) {
            app.player.play(library.allSongs(under: folder), startAt: 0, shuffled: false)
        } else if let track = library.track(path: normalized) {
            let folderSongs = library.folder(at: track.folder).map { library.songs(in: $0) } ?? [track]
            let index = folderSongs.firstIndex(where: { $0.path == track.path }) ?? 0
            app.player.play(folderSongs, startAt: index, shuffled: false)
        } else {
            // Not in the library (test files): read the file, or every file in the folder, and play that.
            let player = app.player
            Task {
                let tracks = await Self.readOutsideLibrary(normalized)
                if tracks.isEmpty {
                    DebugLog.log("no playable files at \(normalized)")
                } else {
                    DebugLog.log("playing \(tracks.count) file(s) from outside the library")
                    player.play(tracks, startAt: 0, shuffled: false)
                }
            }
        }
    }

    nonisolated private static func readOutsideLibrary(_ path: String) async -> [Track] {
        let url = URL(fileURLWithPath: path)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { return [] }
        let files: [LibraryScanner.FileInfo]
        if isDirectory.boolValue {
            files = LibraryScanner.listAudioFiles(in: url).files
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        } else {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            files = [LibraryScanner.FileInfo(url: url, path: path, size: Int64(values?.fileSize ?? 0),
                                             modifiedAt: values?.contentModificationDate?.timeIntervalSince1970 ?? 0)]
        }
        var tracks: [Track] = []
        for (index, file) in files.enumerated() {
            for var track in await LibraryScanner.readTracks(file, known: [:], now: Date().timeIntervalSince1970) {
                track.rowID = -Int64(index * 100 + tracks.count + 1)
                tracks.append(track)
            }
        }
        return tracks
    }

    // MARK: Measurements (background)

    /// How long opening, seeking and decoding take with the current decoder.
    nonisolated static func bench(path: String) {
        Task.detached(priority: .userInitiated) {
            let url = URL(fileURLWithPath: path)
            do {
                var started = Date()
                let decoder = try DecoderFactory.open(url)
                DebugLog.log("bench: open \(milliseconds(since: started)) ms, \(decoder.lengthFrames) frames at \(decoder.sampleRate) Hz, \(decoder.channelCount) ch")
                guard let buffer = AVAudioPCMBuffer(pcmFormat: decoder.processingFormat, frameCapacity: 4096) else { return }
                for fraction in [0.1, 0.5, 0.9, 0.98, 0.05] {
                    started = Date()
                    try decoder.seek(to: Int64(Double(decoder.lengthFrames) * fraction))
                    _ = try decoder.read(into: buffer, frames: 4096)
                    DebugLog.log("bench: seek to \(Int(fraction * 100))% and decode 4096 frames: \(milliseconds(since: started)) ms")
                }
                try decoder.seek(to: 0)
                started = Date()
                var total = 0
                while true {
                    let frames = try decoder.read(into: buffer, frames: 4096)
                    if frames == 0 { break }
                    total += frames
                }
                let seconds = Date().timeIntervalSince(started)
                let audioSeconds = Double(total) / decoder.sampleRate
                DebugLog.log("bench: decoded \(String(format: "%.1f", audioSeconds)) s of audio in \(String(format: "%.2f", seconds)) s (\(Int(audioSeconds / max(seconds, 0.001)))× real time)")
            } catch {
                DebugLog.log("bench: \(error.localizedDescription)")
            }
        }
    }

    /// Decodes a file and a WAV of what it should be, whole and after seeks, and says how far
    /// apart they are: nothing for a lossless format, the coding noise for a lossy one.
    nonisolated static func compare(_ path: String, with reference: String) {
        Task.detached(priority: .userInitiated) {
            func samples(_ decoder: AudioDecoder, _ limit: Int = .max) throws -> [[Float]] {
                var result = [[Float]](repeating: [], count: decoder.channelCount)
                guard let buffer = AVAudioPCMBuffer(pcmFormat: decoder.processingFormat, frameCapacity: 4096) else { return result }
                while result[0].count < limit {
                    let frames = try decoder.read(into: buffer, frames: AVAudioFrameCount(min(4096, limit - result[0].count)))
                    if frames == 0 { break }
                    for channel in result.indices {
                        result[channel] += UnsafeBufferPointer(start: buffer.floatChannelData![channel], count: frames)
                    }
                }
                return result
            }
            let name = (path as NSString).lastPathComponent
            do {
                let decoder = try DecoderFactory.open(URL(fileURLWithPath: path))
                let right = try samples(AppleAudioDecoder(url: URL(fileURLWithPath: reference)))
                let started = Date()
                let got = try samples(decoder)
                let seconds = Date().timeIntervalSince(started)
                var worst: Float = 0
                var noise = 0.0
                var signal = 0.0
                for channel in 0..<min(got.count, right.count) {
                    for index in 0..<min(got[channel].count, right[channel].count) {
                        let difference = got[channel][index] - right[channel][index]
                        worst = max(worst, abs(difference))
                        noise += Double(difference * difference)
                        signal += Double(right[channel][index] * right[channel][index])
                    }
                }
                var wrongSeeks = 0
                var worstSeek: Float = 0
                for step in 0..<60 {
                    let frame = decoder.lengthFrames * Int64((step * 37) % 60) / 60 + Int64(step * 7)
                    try decoder.seek(to: frame)
                    let part = try samples(decoder, 5000)
                    let expected = min(5000, Int(decoder.lengthFrames - frame))
                    var most: Float = part[0].count == expected ? 0 : 9
                    for index in 0..<min(part[0].count, got[0].count - Int(frame)) {
                        most = max(most, abs(part[0][index] - got[0][Int(frame) + index]))
                    }
                    if most > 0 { wrongSeeks += 1 }
                    worstSeek = max(worstSeek, most)
                }
                DebugLog.log("compare: \(name): \(got[0].count) frames (header \(decoder.lengthFrames), reference \(right[0].count)), largest difference \(worst), "
                    + "signal to noise \(noise == 0 ? "exact" : String(format: "%.1f dB", 10 * log10(signal / noise))), seeks that differ \(wrongSeeks) of 60 by at most \(worstSeek), "
                    + "\(Int(Double(got[0].count) / decoder.sampleRate / max(seconds, 0.0001)))× real time")
            } catch {
                DebugLog.log("compare: \(name): \(error.localizedDescription)")
            }
        }
    }

    /// Decodes FLAC files fully and compares the samples with the MD5 checksum stored in each
    /// file's header. A match means the decoder's output is bit-exact.
    nonisolated static func verify(paths: [String]) {
        Task.detached(priority: .utility) {
            var matched = 0
            var mismatched: [String] = []
            var skipped = 0
            let started = Date()
            for (index, path) in paths.enumerated() {
                let url = URL(fileURLWithPath: path)
                switch verifyOne(url) {
                case .some(true): matched += 1
                case .some(false): mismatched.append(url.lastPathComponent)
                case .none: skipped += 1
                }
                if (index + 1) % 25 == 0 {
                    DebugLog.log("verify: \(index + 1) of \(paths.count) checked")
                }
            }
            DebugLog.log("verify: \(matched) match, \(mismatched.count) differ, \(skipped) without a checksum or unreadable, \(Int(Date().timeIntervalSince(started))) s")
            for name in mismatched.prefix(20) {
                DebugLog.log("verify: differs: \(name)")
            }
        }
    }

    /// true = samples match the header's MD5, false = they don't, nil = no checksum / can't read.
    nonisolated private static func verifyOne(_ url: URL) -> Bool? {
        guard let metadata = try? FLACMetadata.read(from: url, includePictures: false),
              metadata.md5.contains(where: { $0 != 0 }),
              let decoder = try? DecoderFactory.open(url),
              let buffer = AVAudioPCMBuffer(pcmFormat: decoder.processingFormat, frameCapacity: 8192) else { return nil }
        let bits = metadata.bitsPerSample
        let bytesPerSample = (bits + 7) / 8
        let scale = Double(1 << (bits - 1))
        let channels = Int(decoder.processingFormat.channelCount)
        var hasher = Insecure.MD5()
        var bytes = [UInt8](repeating: 0, count: 8192 * channels * bytesPerSample)
        do {
            while true {
                let frames = try decoder.read(into: buffer, frames: 8192)
                if frames == 0 { break }
                guard let data = buffer.floatChannelData else { return nil }
                var offset = 0
                for frame in 0..<frames {
                    for channel in 0..<channels {
                        let value = (Double(data[channel][frame]) * scale).rounded()
                        let sample = Int32(max(-scale, min(scale - 1, value)))
                        for byte in 0..<bytesPerSample {
                            bytes[offset] = UInt8(truncatingIfNeeded: sample >> (8 * byte))
                            offset += 1
                        }
                    }
                }
                bytes.withUnsafeBufferPointer { pointer in
                    hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(pointer)[0..<offset]))
                }
            }
        } catch {
            return nil
        }
        let digest = Data(hasher.finalize())
        return digest == metadata.md5
    }

    nonisolated private static func milliseconds(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }
}
extension DebugCommands {
    /// What Activity Monitor shows as Memory for FlacDeck, in MB.
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }
}
#endif

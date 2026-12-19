import Foundation
import Observation

/// What's saved between launches, so FlacDeck opens where you left off.
nonisolated struct SavedPlayerState: Codable, Sendable {
    var paths: [String]
    var originalPaths: [String]
    var currentIndex: Int?
    var position: Double
    var shuffle: Bool
    var repeatMode: RepeatMode
    var contextKey: String?
    /// How many songs right after the playing one you added (Play Next, Add to Queue).
    var addedNext: Int?
}

/// The queue, the current song, shuffle and repeat. Screens, keyboard shortcuts,
/// media keys and Control Center all go through this.
@Observable
final class PlayerController {
    private(set) var entries: [QueueEntry] = []
    private(set) var currentEntryID: UUID? {
        didSet {
            // A song you added counts as waiting only until it plays.
            if let currentEntryID {
                addedIDs.remove(currentEntryID)
            }
        }
    }
    private(set) var isPlaying = false {
        didSet {
            if isPlaying != oldValue {
                schedulePoll()
                onPlayingChanged?(isPlaying)
            }
        }
    }
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var shuffle = false
    private(set) var repeatMode: RepeatMode = .off
    private(set) var outputName = ""
    private(set) var outputSampleRate: Double = 0
    private(set) var streamSampleRate: Double = 0
    /// Bits the output keeps (16, 24, 32), 0 when unknown.
    private(set) var outputBits = 0
    /// FlacDeck has the output to itself right now (exclusive mode).
    private(set) var isExclusive = false
    /// Another app playing through the same output right now, if any.
    private(set) var sharedWith: String?
    private(set) var rateNote: String?
    /// The rate the output is switching to right now (the short pause before a song at
    /// another sample rate), nil the rest of the time.
    private(set) var switchingToRate: Double?
    /// ReplayGain (Settings → Playback) and what it does to this song, nil when it has no tags.
    private(set) var replayGainMode = ReplayGainMode.off
    private(set) var replayGain: ReplayGain.Applied?
    /// The equalizer is on and changes the music.
    private(set) var isEqualized = false
    /// False for songs on a drive that isn't connected (set by AppModel from the library).
    @ObservationIgnored var isAvailable: (Track) -> Bool = { _ in true }
    /// A short notice for the player bar, like "Paused because the output changed".
    var notice: String?
    /// Where the queue came from (a folder, a playlist, All Songs).
    private(set) var context: PlayContext?
    /// The volume bar, 0 to 1. On an output whose volume macOS can set, it is the Mac's own
    /// volume (OutputVolume): it moves with the volume keys and FlacDeck plays untouched.
    /// Otherwise it is FlacDeck's own: at 1 the file plays untouched, below that the engine
    /// gets the square, so the bar feels even to the ear.
    var volume: Double = PlayerController.savedVolume {
        didSet {
            let level = min(max(volume, 0), 1)
            if level != volume {
                volume = level
            }
            if volume > 0 {
                volumeBeforeMute = nil
            }
            // A change that came from the Mac (keys, menu bar) is only shown.
            guard !followingOutput else { return }
            if usesOutputVolume {
                outputVolume.setLevel(volume)
            } else {
                AppDefaults.store.set(volume, forKey: "volume")
            }
            applyVolume()
        }
    }
    /// True while the volume bar is the Mac's own volume for its current output.
    private(set) var usesOutputVolume = false
    /// FlacDeck's volume leaves the samples untouched: the Mac's volume is in charge, or
    /// FlacDeck's own is at the top of the bar (counted as exactly 100%).
    var volumeLeavesMusicUntouched: Bool {
        usesOutputVolume || volume >= 0.999
    }
    /// The sleep timer's End of Song: pause when the playing song ends, ready to play the next.
    var pauseAfterCurrentSong = false {
        didSet {
            guard pauseAfterCurrentSong != oldValue else { return }
            syncSource()
            engine.upcomingChanged()
        }
    }

    let engine = PlaybackEngine()
    @ObservationIgnored let outputVolume = OutputVolume()
    @ObservationIgnored private var followingOutput = false
    @ObservationIgnored var nowPlaying: NowPlayingBridge?
    private let source = QueueSource()
    @ObservationIgnored private var originalOrder: [QueueEntry] = []
    /// Songs added with Play Next or Add to Queue that haven't played yet. They play right
    /// after the playing song, ahead of the rest of the playlist, album or folder, and stay
    /// there when shuffle is turned on or off.
    @ObservationIgnored private var addedIDs: Set<UUID> = []
    @ObservationIgnored private var pollTimer: Timer?
    /// Set after a restore: the song is shown but not loaded until play is pressed,
    /// so opening FlacDeck never touches the audio output.
    @ObservationIgnored private var resumePosition: Double?
    @ObservationIgnored private var queueFinished = false
    @ObservationIgnored private var volumeBeforeMute: Double?
    /// The sleep timer's fade-out, 1 the rest of the time. Multiplies the volume.
    @ObservationIgnored var sleepFade: Double = 1 {
        didSet { applyVolume() }
    }
    /// Called when playback paused at the end of a song for the sleep timer.
    @ObservationIgnored var onPausedAfterSong: (() -> Void)?
    /// The music started or stopped. The sleep timer only counts while it plays.
    @ObservationIgnored var onPlayingChanged: ((Bool) -> Void)?
    @ObservationIgnored private var lastSave = Date.distantPast

    /// Called when the playing song changes (and once after a restore).
    @ObservationIgnored var onTrackChange: ((Track?) -> Void)?
    /// Called after every change the desktop widget shows (song, play or pause, Up Next).
    @ObservationIgnored var onStateChange: (() -> Void)?
    @ObservationIgnored weak var history: ListeningHistory?
    @ObservationIgnored private var notifiedPath: String?
    // Listening time of the current song, for the history.
    @ObservationIgnored private var listenTrack: Track?
    @ObservationIgnored private var listenContext: PlayContext?
    @ObservationIgnored private var listenedSeconds: Double = 0
    @ObservationIgnored private var lastTick: Date?
    @ObservationIgnored private var lastListenPosition: Double = 0
    @ObservationIgnored private var lastSeekAt = Date.distantPast
    /// Right after a seek or a restart the engine still reports the old position for a moment.
    /// Until then, a far-off engine position is ignored, so the progress bar doesn't jump back.
    @ObservationIgnored private var holdPositionUntil = Date.distantPast
    /// Saves go out one at a time, in order, so an older state never overwrites a newer one.
    nonisolated private static let stateWriter = DispatchQueue(label: "com.engineeredbyankit.flacdeck.state", qos: .utility)

    init() {
        engine.provider = source
        engine.onEvent = { [weak self] event in
            MainActor.assumeIsolated {
                self?.handle(event)
            }
        }
        schedulePoll()
        outputVolume.onChange = { [weak self] in
            self?.outputVolumeChanged()
        }
        outputVolume.onOutputsChange = { [weak self] in
            self?.refreshOutputs()
        }
        outputVolume.start()
        outputVolumeChanged()
        refreshOutputs()
    }

    /// The outputs connected right now, for the output picker.
    private(set) var outputs: [OutputChoice] = []
    /// The Mac's output, shown next to "Same as the Mac".
    private(set) var macOutputName = ""

    private func refreshOutputs() {
        let found = CoreAudioHAL.outputChoices().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if found != outputs { outputs = found }
        // In exclusive mode the Mac's output points elsewhere for as long as a song plays.
        if !isExclusive || macOutputName.isEmpty {
            let name = CoreAudioHAL.name(of: CoreAudioHAL.defaultOutputDevice())
            if name != macOutputName { macOutputName = name }
        }
    }

    /// Plays through this output from now on, or through the Mac's (nil).
    func setOutput(_ uid: String?) {
        engine.setOutput(uid)
        outputVolume.chosenUID = uid
    }

    private static var savedVolume: Double {
        let stored = AppDefaults.store.object(forKey: "volume") as? Double ?? 1
        return min(max(stored, 0), 1)
    }

    private func applyVolume() {
        // With the Mac's own volume in charge, or FlacDeck's own at the top of the bar, FlacDeck
        // sends the music untouched, all but the sleep timer's fade.
        let own = volumeLeavesMusicUntouched ? 1 : volume * volume
        engine.setVolume(Float(own * min(max(sleepFade, 0), 1)))
    }

    /// The Mac's output, or its volume or mute, changed: the keys, the menu bar, another app,
    /// or headphones that came or went.
    private func outputVolumeChanged() {
        let level = outputVolume.level
        let wasUsing = usesOutputVolume
        usesOutputVolume = level != nil
        followingOutput = true
        if let level {
            let shown = outputVolume.isMuted ? 0 : level
            if !outputVolume.isEcho(of: shown), abs(shown - volume) > 0.001 {
                volume = shown
            }
        } else if wasUsing {
            // An output macOS can't set the volume of: back to FlacDeck's own.
            volume = Self.savedVolume
        }
        followingOutput = false
        applyVolume()
    }

    func toggleMute() {
        // The Mac's own mute when its output has one, like the mute key.
        if usesOutputVolume, outputVolume.setMuted(!outputVolume.isMuted) {
            return
        }
        if volume > 0 {
            volumeBeforeMute = volume
            volume = 0
        } else {
            volume = volumeBeforeMute ?? 1
        }
    }

    /// Reads the engine 10 times a second while playing (the progress bar moves), once a
    /// second otherwise, so an idle FlacDeck barely wakes the Mac.
    private func schedulePoll() {
        pollTimer?.invalidate()
        let interval: TimeInterval = isPlaying ? 0.1 : 1.0
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.poll()
            }
        }
        timer.tolerance = isPlaying ? 0.02 : 0.3
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    var currentIndex: Int? {
        entries.firstIndex { $0.id == currentEntryID }
    }

    var currentEntry: QueueEntry? {
        currentIndex.map { entries[$0] }
    }

    var currentTrack: Track? {
        currentEntry?.track
    }

    var hasQueue: Bool { !entries.isEmpty }

    // MARK: Starting playback

    /// Makes `tracks` the queue and plays from `index`. With shuffle on, the clicked song plays
    /// first and the rest is shuffled. A nil `index` starts at a random song.
    func play(_ tracks: [Track], startAt index: Int? = 0, shuffled: Bool? = nil, context: PlayContext? = nil) {
        guard !tracks.isEmpty else { return }
        // Songs on a drive that isn't connected are left out of the queue. It starts at the
        // first song from `index` on that can play.
        var list = tracks
        var index = index
        if tracks.contains(where: { !isAvailable($0) }) {
            list = []
            var newIndex: Int?
            for (position, track) in tracks.enumerated() where isAvailable(track) {
                if let start = index, newIndex == nil, position >= start {
                    newIndex = list.count
                }
                list.append(track)
            }
            guard !list.isEmpty else {
                notice = tracks.count == 1 ? Self.notConnectedNotice(tracks[0]) : "These songs are on a drive that isn't connected"
                return
            }
            if index != nil {
                index = newIndex ?? 0
            }
        }
        let leftOut = list.count < tracks.count
        let newEntries = list.map(QueueEntry.init(track:))
        self.context = context
        addedIDs.removeAll()
        originalOrder = newEntries
        shuffle = shuffled ?? shuffle
        let first: QueueEntry
        if let index, newEntries.indices.contains(index) {
            first = newEntries[index]
        } else {
            first = newEntries.randomElement() ?? newEntries[0]
        }
        if shuffle {
            entries = [first] + newEntries.filter { $0.id != first.id }.shuffled()
        } else {
            entries = newEntries
        }
        syncSource()
        begin(first, at: 0)
        if leftOut {
            notice = "Songs on a drive that isn't connected were left out"
        }
    }

    /// Play or double-click on a list: one song chosen plays the whole list from it; several
    /// chosen play just those, in the list's order.
    func play(_ list: [Track], chosen: (Track) -> Bool, shuffled: Bool? = nil, context: PlayContext?) {
        play(list, places: list.indices.filter { chosen(list[$0]) }, shuffled: shuffled, context: context)
    }

    /// The same with the chosen songs' places in the list, for a list that can have the same
    /// song twice (a playlist).
    func play(_ list: [Track], places: [Int], shuffled: Bool? = nil, context: PlayContext?) {
        guard let first = places.first else { return }
        if places.count > 1 {
            play(places.map { list[$0] }, startAt: 0, shuffled: shuffled, context: context)
        } else if isAvailable(list[first]) {
            play(list, startAt: first, shuffled: shuffled, context: context)
        } else {
            notice = Self.notConnectedNotice(list[first])
        }
    }

    /// Plays a whole folder (or any list) in random order.
    func shufflePlay(_ tracks: [Track], context: PlayContext? = nil) {
        play(tracks, startAt: nil, shuffled: true, context: context)
    }

    /// Puts songs right after the playing one, ahead of anything added before.
    func playNext(_ tracks: [Track]) {
        let tracks = playable(tracks)
        guard !tracks.isEmpty else { return }
        guard let index = currentIndex else {
            play(tracks, startAt: 0, shuffled: false)
            return
        }
        let added = tracks.map(QueueEntry.init(track:))
        entries.insert(contentsOf: added, at: index + 1)
        if let originalIndex = originalOrder.firstIndex(where: { $0.id == currentEntryID }) {
            originalOrder.insert(contentsOf: added, at: originalIndex + 1)
        } else {
            originalOrder.append(contentsOf: added)
        }
        addedIDs.formUnion(added.map(\.id))
        queueEdited()
    }

    /// Puts songs after the playing one and after the songs added before them, ahead of the
    /// rest of what's playing (a playlist, an album), so they come up next in the order
    /// they were added.
    func addToQueue(_ tracks: [Track]) {
        let tracks = playable(tracks)
        guard !tracks.isEmpty else { return }
        guard let index = currentIndex else {
            play(tracks, startAt: 0, shuffled: false)
            return
        }
        let added = tracks.map(QueueEntry.init(track:))
        entries.insert(contentsOf: added, at: endOfAdded(after: index, in: entries))
        if let originalIndex = originalOrder.firstIndex(where: { $0.id == currentEntryID }) {
            originalOrder.insert(contentsOf: added, at: endOfAdded(after: originalIndex, in: originalOrder))
        } else {
            originalOrder.append(contentsOf: added)
        }
        addedIDs.formUnion(added.map(\.id))
        queueEdited()
    }

    /// The songs that can play; a notice when some can't.
    private func playable(_ tracks: [Track]) -> [Track] {
        let available = tracks.filter(isAvailable)
        if available.count < tracks.count {
            notice = tracks.count == 1 ? Self.notConnectedNotice(tracks[0]) : "Songs on a drive that isn't connected were left out"
        }
        return available
    }

    private static func notConnectedNotice(_ track: Track) -> String {
        "“\(track.title)” is on a drive that isn't connected"
    }

    /// The song's file is there to play.
    private func canPlay(_ track: Track) -> Bool {
        isAvailable(track) && FileManager.default.fileExists(atPath: track.filePath)
    }

    /// The next entry after `index` that can play, without going around.
    private func playableIndex(after index: Int) -> Int? {
        entries.indices.dropFirst(index + 1).first { canPlay(entries[$0].track) }
    }

    /// The entry before `index` that can play, without going around.
    private func playableIndex(before index: Int) -> Int? {
        entries.indices.prefix(index).last { canPlay(entries[$0].track) }
    }

    /// The place right after the songs you added that follow `index` in `list`.
    private func endOfAdded(after index: Int, in list: [QueueEntry]) -> Int {
        var end = index + 1
        while end < list.count, addedIDs.contains(list[end].id) {
            end += 1
        }
        return end
    }

    /// The songs you added that are still to come, in play order.
    private var waitingAdded: [QueueEntry] {
        guard let index = currentIndex else { return [] }
        return entries.dropFirst(index + 1).filter { addedIDs.contains($0.id) }
    }

    /// Songs after the playing one, in play order.
    func upcoming(limit: Int) -> [QueueEntry] {
        guard let index = currentIndex else { return Array(entries.prefix(limit)) }
        var result = Array(entries.dropFirst(index + 1).prefix(limit))
        if result.count < limit, repeatMode == .all {
            result += entries.prefix(min(index, limit - result.count))
        }
        return result
    }

    func play(entryID: UUID) {
        guard let entry = entries.first(where: { $0.id == entryID }) else { return }
        begin(entry, at: 0)
    }

    // MARK: Editing Up Next

    /// The songs after the playing one, in play order.
    var upNext: [QueueEntry] {
        guard let index = currentIndex else { return entries }
        return Array(entries.dropFirst(index + 1))
    }

    var upNextCount: Int {
        entries.count - (currentIndex.map { $0 + 1 } ?? 0)
    }

    /// The first songs of Up Next, for the lists that show it: with a big library shuffled, the
    /// whole queue is too much to go through at every change.
    var upNextStart: [QueueEntry] {
        Array(entries.dropFirst(currentIndex.map { $0 + 1 } ?? 0).prefix(Self.upNextShown))
    }
    static let upNextShown = 500

    /// Moves songs within Up Next. Offsets count from the first song after the playing one,
    /// the way a list's drag and drop reports them.
    func moveUpNext(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let start = (currentIndex ?? -1) + 1
        guard start <= entries.count else { return }
        let tail = Array(entries[start...])
        let valid = offsets.filter { tail.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let moving = valid.map { tail[$0] }
        var rest = tail.enumerated().filter { !valid.contains($0.offset) }.map(\.element)
        let target = destination - valid.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: min(max(target, 0), rest.count))
        guard rest.map(\.id) != tail.map(\.id) else { return }
        entries.replaceSubrange(start..., with: rest)
        if !shuffle {
            // Turning shuffle on and off again keeps this order.
            originalOrder = entries
        }
        queueEdited()
    }

    /// Takes songs out of the queue. The playing song stays.
    func removeFromUpNext(_ ids: Set<UUID>) {
        var removing = ids
        if let currentEntryID {
            removing.remove(currentEntryID)
        }
        guard entries.contains(where: { removing.contains($0.id) }) else { return }
        entries.removeAll { removing.contains($0.id) }
        originalOrder.removeAll { removing.contains($0.id) }
        addedIDs.subtract(removing)
        queueEdited()
    }

    /// Empties Up Next. The playing song (and the ones before it) stay.
    func clearUpNext() {
        guard let index = currentIndex, index + 1 < entries.count else { return }
        let removing = Set(entries[(index + 1)...].map(\.id))
        entries.removeSubrange((index + 1)...)
        originalOrder.removeAll { removing.contains($0.id) }
        addedIDs.subtract(removing)
        queueEdited()
    }

    private func queueEdited() {
        syncSource()
        engine.upcomingChanged()
        saveState(force: true)
        onStateChange?()
    }

    private func begin(_ entry: QueueEntry, at seconds: Double) {
        commitListen()
        currentEntryID = entry.id
        position = seconds
        holdPositionUntil = Date().addingTimeInterval(0.6)
        duration = entry.track.duration
        isPlaying = true
        resumePosition = nil
        queueFinished = false
        notice = nil
        engine.play(entry.playbackItem, from: seconds)
        refreshNowPlaying()
        saveState(force: true)
    }

    // MARK: Transport

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        engine.pause()
        refreshNowPlaying()
        saveState(force: true)
    }

    func resume() {
        guard !isPlaying else { return }
        guard let entry = currentEntry ?? entries.first else { return }
        if let resumePosition {
            begin(entry, at: resumePosition)
        } else if queueFinished, let index = currentIndex, index + 1 < entries.count {
            // Songs were added after the queue ran out: go on with them.
            begin(entries[index + 1], at: 0)
        } else if queueFinished || engine.status.entryID == nil {
            begin(entry, at: queueFinished ? 0 : position)
        } else {
            isPlaying = true
            notice = nil
            engine.resume()
            refreshNowPlaying()
        }
    }

    func next() {
        guard let index = currentIndex else { return }
        if let following = playableIndex(after: index) {
            begin(entries[following], at: 0)
        } else if repeatMode == .all, let first = playableIndex(after: -1) {
            begin(entries[first], at: 0)
        } else {
            // End of the queue: stop, ready to play the last song again.
            engine.stop()
            isPlaying = false
            position = 0
            refreshNowPlaying()
        }
    }

    func previous() {
        guard let index = currentIndex else { return }
        if position > 3 {
            seek(to: 0)
        } else if let earlier = playableIndex(before: index) {
            begin(entries[earlier], at: 0)
        } else if repeatMode == .all, entries.count > 1, let last = playableIndex(before: entries.count), last != index {
            begin(entries[last], at: 0)
        } else {
            seek(to: 0)
        }
    }

    func seek(to seconds: Double) {
        guard currentEntry != nil else { return }
        let target = max(0, min(seconds, max(duration - 0.05, 0)))
        position = target
        lastSeekAt = Date()
        holdPositionUntil = lastSeekAt.addingTimeInterval(0.6)
        lastListenPosition = target
        if resumePosition != nil {
            resumePosition = target
        } else if queueFinished {
            if let entry = currentEntry {
                begin(entry, at: target)
            }
            return
        } else {
            engine.seek(to: target)
        }
        refreshNowPlaying()
        saveState(force: true)
    }

    func skip(by seconds: Double) {
        seek(to: position + seconds)
    }

    func toggleShuffle() {
        shuffle.toggle()
        let current = currentEntry
        // Songs you added stay right after the playing one either way.
        let waiting = waitingAdded
        let waitingIDs = Set(waiting.map(\.id))
        if shuffle {
            let rest = originalOrder.filter { $0.id != current?.id && !waitingIDs.contains($0.id) }.shuffled()
            entries = (current.map { [$0] } ?? []) + waiting + rest
        } else {
            var order = originalOrder.filter { !waitingIDs.contains($0.id) }
            if let current, let at = order.firstIndex(where: { $0.id == current.id }) {
                order.insert(contentsOf: waiting, at: at + 1)
            } else {
                order.insert(contentsOf: waiting, at: 0)
            }
            originalOrder = order
            entries = order
        }
        syncSource()
        engine.upcomingChanged()
        saveState(force: true)
        onStateChange?()
    }

    func cycleRepeat() {
        repeatMode = repeatMode.next
        syncSource()
        engine.upcomingChanged()
        saveState(force: true)
        onStateChange?()
    }

    // MARK: Engine events and polling

    private func handle(_ event: EngineEvent) {
        switch event {
        case .started(let entryID):
            if entryID != currentEntryID, let entry = entries.first(where: { $0.id == entryID }) {
                commitListen()
                currentEntryID = entryID
                duration = entry.track.duration
                position = 0
                refreshNowPlaying()
                saveState(force: true)
            }
        case .finished:
            commitListen()
            isPlaying = false
            if pauseAfterCurrentSong {
                // The sleep timer: stop here, with the next song ready to play.
                pauseAfterCurrentSong = false
                onPausedAfterSong?()
                if let entry = entryAfterCurrent() {
                    currentEntryID = entry.id
                    duration = entry.track.duration
                    position = 0
                    resumePosition = 0
                    queueFinished = false
                    refreshNowPlaying()
                    saveState(force: true)
                    return
                }
            }
            queueFinished = true
            position = duration
            refreshNowPlaying()
            saveState(force: true)
        case .failed(let entryID, let message):
            let track = entries.first(where: { $0.id == entryID })?.track
            let name = track?.title ?? "a song"
            if let track, !FileManager.default.fileExists(atPath: track.filePath) {
                // A drive unplugged or a file moved: say so plainly.
                notice = isAvailable(track) ? "Couldn't find “\(name)”. It was moved or deleted" : Self.notConnectedNotice(track)
            } else {
                notice = "Couldn't play “\(name)”: \(message)"
            }
            if entryID == currentEntryID, isPlaying,
               let index = entries.firstIndex(where: { $0.id == entryID }) {
                if let following = playableIndex(after: index) {
                    begin(entries[following], at: 0)
                } else {
                    isPlaying = false
                    refreshNowPlaying()
                }
            }
        case .pausedForOutputChange:
            isPlaying = false
            notice = "Paused because the output changed"
            refreshNowPlaying()
            saveState(force: true)
        }
    }

    private func poll() {
        let status = engine.status
        tickListening(status)
        if resumePosition == nil, status.entryID != nil, status.entryID == currentEntryID {
            let gap = abs(status.position - position)
            let settling = Date() < holdPositionUntil
            if gap > 0.04, !(settling && gap > 0.5) {
                position = status.position
            }
            if status.duration > 0, abs(status.duration - duration) > 0.01 {
                duration = status.duration
            }
        }
        if outputName != status.deviceName { outputName = status.deviceName }
        if outputSampleRate != status.deviceSampleRate { outputSampleRate = status.deviceSampleRate }
        if streamSampleRate != status.streamSampleRate { streamSampleRate = status.streamSampleRate }
        if rateNote != status.rateNote { rateNote = status.rateNote }
        if switchingToRate != status.switchingToRate { switchingToRate = status.switchingToRate }
        if replayGainMode != status.replayGainMode { replayGainMode = status.replayGainMode }
        if replayGain != status.replayGain { replayGain = status.replayGain }
        if isEqualized != status.isEqualized { isEqualized = status.isEqualized }
        if outputBits != status.outputBits { outputBits = status.outputBits }
        if isExclusive != status.isExclusive {
            isExclusive = status.isExclusive
            if !isExclusive {
                // The output is shared again: the bar follows the Mac's output once more.
                outputVolume.followOutput()
                outputVolumeChanged()
            }
        }
        if sharedWith != status.sharedWith { sharedWith = status.sharedWith }
        if isPlaying {
            saveState()
        }
    }

    private func syncSource() {
        source.update(entries: entries, repeatMode: repeatMode, stopAfterCurrent: pauseAfterCurrentSong)
    }

    /// What would play after the current song, following repeat.
    private func entryAfterCurrent() -> QueueEntry? {
        guard let index = currentIndex else { return nil }
        switch repeatMode {
        case .one:
            return entries[index]
        case .all:
            return entries[(index + 1) % entries.count]
        case .off:
            return index + 1 < entries.count ? entries[index + 1] : nil
        }
    }

    private func refreshNowPlaying() {
        nowPlaying?.update(track: currentTrack, isPlaying: isPlaying, position: position, duration: duration)
        if notifiedPath != currentTrack?.path {
            notifiedPath = currentTrack?.path
            onTrackChange?(currentTrack)
        }
        onStateChange?()
    }

    // MARK: Listening history

    /// Adds the time since the last poll while the current song really plays.
    private func tickListening(_ status: EngineStatus) {
        let now = Date()
        defer { lastTick = isPlaying ? now : nil }
        guard isPlaying, resumePosition == nil, status.entryID != nil, status.entryID == currentEntryID,
              let track = currentTrack else { return }
        // On Repeat One the song starts over with no new "started" event: count each time round.
        if listenTrack?.path == track.path, status.position + 2 < lastListenPosition,
           now.timeIntervalSince(lastSeekAt) > 1.5 {
            commitListen()
        }
        lastListenPosition = status.position
        if listenTrack?.path != track.path {
            commitListen()
            listenTrack = track
            listenContext = context
            listenedSeconds = 0
        }
        if let lastTick {
            listenedSeconds += min(now.timeIntervalSince(lastTick), 1)
        }
    }

    /// Saves the current listen to the history (if it was long enough) and starts a new count.
    private func commitListen() {
        // A song opened from outside the library plays without a trace in the history.
        if let track = listenTrack, listenedSeconds > 0, track.isInLibrary {
            history?.record(path: track.path, seconds: listenedSeconds, duration: track.duration, context: listenContext)
        }
        listenTrack = nil
        listenedSeconds = 0
    }

    // MARK: Remembering where you left off

    func saveState(force: Bool = false, waitUntilWritten: Bool = false) {
        guard force || Date().timeIntervalSince(lastSave) > 10 else { return }
        guard !entries.isEmpty else { return }
        lastSave = Date()
        let state = SavedPlayerState(
            paths: entries.map(\.track.path),
            originalPaths: originalOrder.map(\.track.path),
            currentIndex: currentIndex,
            position: position,
            shuffle: shuffle,
            repeatMode: repeatMode,
            contextKey: context?.key,
            addedNext: currentIndex.map { endOfAdded(after: $0, in: entries) - $0 - 1 }
        )
        let url = AppPaths.playerStateURL
        let write: @Sendable () -> Void = {
            if let data = try? JSONEncoder().encode(state) {
                try? data.write(to: url, options: .atomic)
            }
        }
        if waitUntilWritten {
            Self.stateWriter.sync(execute: write)
        } else {
            Self.stateWriter.async(execute: write)
        }
    }

    /// Brings back the last queue and position without starting playback.
    func restoreState(library: LibraryModel) {
        guard entries.isEmpty,
              let data = try? Data(contentsOf: AppPaths.playerStateURL),
              let state = try? JSONDecoder().decode(SavedPlayerState.self, from: data) else { return }
        var restored: [QueueEntry] = []
        var currentID: UUID?
        for (index, path) in state.paths.enumerated() {
            guard let track = library.track(path: path) else { continue }
            let entry = QueueEntry(track: track)
            restored.append(entry)
            if index == state.currentIndex {
                currentID = entry.id
            }
        }
        guard !restored.isEmpty else { return }
        var pool = Dictionary(grouping: restored, by: \.track.path)
        var original: [QueueEntry] = []
        for path in state.originalPaths {
            if var matches = pool[path], !matches.isEmpty {
                original.append(matches.removeFirst())
                pool[path] = matches
            }
        }
        let placed = Set(original.map(\.id))
        original += restored.filter { !placed.contains($0.id) }

        entries = restored
        originalOrder = original
        shuffle = state.shuffle
        repeatMode = state.repeatMode
        context = state.contextKey.flatMap(PlayContext.init(key:))
        currentEntryID = currentID ?? restored[0].id
        if let index = currentIndex, let count = state.addedNext, count > 0 {
            addedIDs = Set(entries.dropFirst(index + 1).prefix(count).map(\.id))
        }
        duration = currentTrack?.duration ?? 0
        position = currentID == nil ? 0 : min(state.position, duration)
        resumePosition = position
        syncSource()
        refreshNowPlaying()
        DebugLog.log("Restored queue of \(entries.count), at \(currentTrack?.title ?? "?") \(Format.time(position))")
    }

    /// A drive is about to be ejected. If the song is on it, FlacDeck closes it and shows it
    /// paused, so the eject goes through; Play picks it up again once the drive is back.
    func driveWillEject(_ volumePath: String) {
        let prefix = volumePath == "/" ? "/" : volumePath + "/"
        guard engine.releaseFiles(under: prefix) else { return }
        let wasPlaying = isPlaying
        isPlaying = false
        resumePosition = position
        if wasPlaying {
            notice = "Paused because the drive with this song was ejected"
        }
        refreshNowPlaying()
        saveState(force: true)
    }

    /// Settings → Sound → Exclusive mode.
    func setExclusiveMode(_ enabled: Bool) {
        engine.setExclusiveMode(enabled)
    }

    /// Settings → Playback → Crossfade.
    func setCrossfade(_ seconds: Double) {
        engine.setCrossfade(seconds)
    }

    /// Settings → Equalizer.
    func setEqualizer(_ settings: EqualizerSettings) {
        engine.setEqualizer(settings)
    }

    /// Settings → Playback → ReplayGain.
    func setReplayGain(_ mode: ReplayGainMode) {
        engine.setReplayGain(mode)
    }

    /// Settings → Sound → Silence after a rate change.
    func setRateChangeSilence(_ seconds: Double) {
        engine.setRateChangeSilence(seconds)
    }

    /// Called when the app quits.
    func shutdown() {
        commitListen()
        saveState(force: true, waitUntilWritten: true)
        engine.shutdown()
    }
}

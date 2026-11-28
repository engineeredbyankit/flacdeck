import AVFoundation
import Atomics
import AudioToolbox
import CoreAudio
import Foundation

// MARK: - Types shared with the player

/// One queue entry the engine can play.
nonisolated struct PlaybackItem: Sendable, Equatable {
    let entryID: UUID
    let url: URL
    let name: String
}

nonisolated protocol PlaybackItemProvider: AnyObject {
    /// What plays after `entryID` when it ends on its own (nil = stop). Called from the decoder thread.
    func item(after entryID: UUID) -> PlaybackItem?
}

nonisolated enum EngineEvent: Sendable {
    /// A queue entry became audible: playback started, or a gapless move to the next song.
    case started(entryID: UUID)
    /// The queue ran out.
    case finished
    /// A file couldn't be opened or decoded.
    case failed(entryID: UUID, message: String)
    /// Paused because the output went away (headphones unplugged, Bluetooth disconnected).
    case pausedForOutputChange
}

nonisolated struct EngineStatus: Sendable, Equatable {
    var entryID: UUID?
    var position: Double = 0
    var duration: Double = 0
    var isPlaying = false
    var streamSampleRate: Double = 0
    var deviceSampleRate: Double = 0
    var deviceName = ""
    /// Set when the output isn't running at the song's own rate, with the reason.
    var rateNote: String?
}

// MARK: - Internal bookkeeping

/// A file being decoded.
nonisolated final class EngineTrack: @unchecked Sendable {
    let item: PlaybackItem
    let decoder: AudioDecoder
    let startFrame: Int64

    init(item: PlaybackItem, decoder: AudioDecoder, startFrame: Int64) {
        self.item = item
        self.decoder = decoder
        self.startFrame = startFrame
    }
}

/// Where a song's samples start in the ring buffer.
nonisolated struct EngineSegment {
    let item: PlaybackItem
    let ringStart: Int64
    let fileStart: Int64
    let sampleRate: Double
    let lengthFrames: Int64
}

/// The next song needs a different sample rate, so it waits until the current one has played out.
nonisolated struct EnginePendingSwitch {
    let track: EngineTrack
    let boundary: Int64
}

// MARK: - Engine

/// Plays files gaplessly through AVAudioEngine.
///
/// - A decoder thread decodes a few seconds ahead into a ring buffer.
/// - The audio thread only copies samples from the ring buffer to the output.
/// - Songs at the same sample rate follow each other in the ring buffer with no gap.
/// - When the next song has another rate, the output device is switched to that rate
///   after the current song has fully played.
/// - It follows the Mac's output device and never changes which device that is.
///
/// All control work runs on one serial queue, so the main thread never waits on audio hardware.
nonisolated final class PlaybackEngine: @unchecked Sendable {
    /// Called on the main queue.
    var onEvent: (@Sendable (EngineEvent) -> Void)?
    weak var provider: PlaybackItemProvider?

    private static let lastDeviceKey = "lastOutputDeviceUID"
    private static let headphonesDataSource: UInt32 = 0x6864_706E // 'hdpn'

    // Control-queue state.
    private let control = DispatchQueue(label: "com.engineeredbyankit.flacdeck.engine", qos: .userInitiated)
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var renderContext: RenderContext?
    private var deviceID: AudioDeviceID = 0
    private var deviceName = ""
    private var deviceRateNote: String?
    private var wantsToPlay = false {
        didSet {
            if wantsToPlay != oldValue { updateTickRate() }
        }
    }
    private var latencyFrames: Int64 = 0
    /// The listener's volume (control queue), kept for each new audio graph.
    private var volume: Float = 1
    private var lastStartedEntry: UUID?
    private var pausedAt: (item: PlaybackItem, frame: Int64)?
    private var drainedSince: DispatchTime?
    private var originalRates: [AudioDeviceID: Double] = [:]
    private var tickTimer: DispatchSourceTimer?
    private var underrunsLogged = 0
    private var dataSourceDevice: AudioDeviceID = 0
    private var dataSourceBlock: AudioObjectPropertyListenerBlock?
    private var lastDataSource: UInt32?
    /// Set when FlacDeck changes the device's sample rate. The next start waits for Core Audio
    /// to reconfigure the engine before it lets sound through (see startPlayback).
    private var rateSettle: (until: DispatchTime, baseline: Int)?
    /// AVAudioEngineConfigurationChange notifications so far. Counted on Core Audio's thread.
    private let configurationChanges = ManagedAtomic<Int>(0)

    // Shared with the decoder thread; guarded by `lock`.
    private let lock = NSLock()
    private var ring: PCMRingBuffer?
    private var ringRate: Double = 0
    private var current: EngineTrack?
    private var segments: [EngineSegment] = []
    private var needsNextAfter: PlaybackItem?
    private var pending: EnginePendingSwitch?
    private var endOfStream: Int64?
    private var generation = 0

    private let wake = DispatchSemaphore(value: 0)
    private let statusLock = NSLock()
    private var currentStatus = EngineStatus()

    init() {
        let thread = Thread { [unowned self] in
            self.decodeLoop()
        }
        thread.name = "FlacDeck decoder"
        thread.qualityOfService = .userInteractive
        thread.start()
        control.async {
            self.installListeners()
            self.startTicking()
        }
    }

    // MARK: Public API (any thread)

    var status: EngineStatus {
        statusLock.withLock { currentStatus }
    }

    func play(_ item: PlaybackItem, from seconds: Double = 0) {
        control.async { self.startItem(item, at: .seconds(seconds)) }
    }

    func pause() {
        control.async { self.pauseInternal() }
    }

    func resume() {
        control.async { self.resumeInternal() }
    }

    func seek(to seconds: Double) {
        control.async { self.seekInternal(to: seconds) }
    }

    func stop() {
        control.async { self.stopInternal() }
    }

    /// The queue changed: if the song after the current one was already decoded ahead
    /// and is no longer next, it's dropped and the real next song is decoded instead.
    func upcomingChanged() {
        control.async { self.reconsiderUpcoming() }
    }

    /// 0 is silent, 1 plays the file untouched. Takes effect within one audio buffer.
    func setVolume(_ volume: Float) {
        control.async {
            self.volume = volume
            self.renderContext?.setVolume(volume)
        }
    }

    /// Stops playback and puts every output back at the sample rate it had before FlacDeck changed it.
    func shutdown() {
        control.sync {
            self.stopInternal()
            self.restoreDeviceRates()
        }
    }

    func diagnostics(_ completion: @escaping @Sendable ([String]) -> Void) {
        control.async {
            var lines: [String] = []
            let status = self.status
            lines.append("engine running: \(self.engine.isRunning), wants to play: \(self.wantsToPlay)")
            lines.append("output: \(self.deviceName) at \(Format.sampleRate(status.deviceSampleRate)), stream \(Format.sampleRate(status.streamSampleRate))")
            if let note = status.rateNote { lines.append("rate note: \(note)") }
            lines.append("latency: \(self.latencyFrames) frames")
            lines.append("position: \(String(format: "%.2f", status.position)) / \(String(format: "%.2f", status.duration))")
            self.lock.withLock {
                if let ring = self.ring {
                    lines.append("ring: \(ring.availableToRead) buffered of \(ring.capacity), read \(ring.framesRead), written \(ring.framesWritten)")
                }
                lines.append("segments: " + self.segments.map { "\($0.item.name)@\($0.ringStart)" }.joined(separator: ", "))
                if let pending = self.pending { lines.append("pending rate switch at \(pending.boundary) to \(pending.track.decoder.sampleRate)") }
                if let end = self.endOfStream { lines.append("end of queue at \(end)") }
            }
            if let context = self.renderContext {
                lines.append("dropout frames so far: \(context.underrunFrames.load(ordering: .relaxed))")
            }
            completion(lines)
        }
    }

    // MARK: Starting, pausing, seeking (control queue)

    private enum StartPosition {
        case seconds(Double)
        case frame(Int64)
    }

    private func startItem(_ item: PlaybackItem, at position: StartPosition) {
        let started = DispatchTime.now()
        fadeOutAndPause()
        let track: EngineTrack
        do {
            let decoder = try DecoderFactory.open(item.url)
            var frame: Int64
            switch position {
            case .seconds(let seconds): frame = Int64(seconds * decoder.sampleRate)
            case .frame(let value): frame = value
            }
            frame = max(0, min(frame, max(decoder.lengthFrames - 1, 0)))
            if frame > 0 {
                try decoder.seek(to: frame)
            }
            track = EngineTrack(item: item, decoder: decoder, startFrame: frame)
        } catch {
            DebugLog.log("Can't open \(item.url.lastPathComponent): \(error.localizedDescription)")
            wantsToPlay = false
            clearPipeline()
            publishStatus()
            emit(.failed(entryID: item.entryID, message: error.localizedDescription))
            return
        }

        guard prepareOutput(forRate: track.decoder.sampleRate) else {
            wantsToPlay = false
            publishStatus()
            emit(.failed(entryID: item.entryID, message: "No audio output is available."))
            return
        }
        load(track)
        lastStartedEntry = nil
        pausedAt = nil
        wantsToPlay = true
        waitForPreroll()
        startPlayback(track.startFrame > 0 ? .fadeIn : .unity)
        publishStatus()
        DebugLog.log("Play \(item.name) from \(Format.time(Double(track.startFrame) / track.decoder.sampleRate)): sound in \(milliseconds(since: started)) ms")
    }

    private func pauseInternal() {
        guard wantsToPlay else { return }
        pausedAt = audiblePosition()
        wantsToPlay = false
        fadeOutAndPause()
        publishStatus()
    }

    private func resumeInternal() {
        guard !wantsToPlay else { return }
        let rate = lock.withLock { segments.isEmpty ? 0 : ringRate }
        guard rate > 0 else { return }
        let previousDevice = deviceID
        guard prepareOutput(forRate: rate) else { return }
        let latencySeconds = Double(latencyFrames) / rate
        if let paused = pausedAt, latencySeconds > 0.05 || deviceID != previousDevice {
            // Outputs with a big buffer (Bluetooth) lose what was still in flight when paused,
            // so restart from what was actually heard.
            startItem(paused.item, at: .frame(paused.frame))
            return
        }
        wantsToPlay = true
        pausedAt = nil
        startPlayback(.fadeIn)
        publishStatus()
    }

    private func seekInternal(to seconds: Double) {
        guard let heard = audiblePosition() else { return }
        let item = heard.item
        let started = DispatchTime.now()
        let wasPlaying = wantsToPlay
        fadeOutAndPause()
        do {
            let decoder = try DecoderFactory.open(item.url)
            let frame = max(0, min(Int64(seconds * decoder.sampleRate), max(decoder.lengthFrames - 1, 0)))
            try decoder.seek(to: frame)
            let track = EngineTrack(item: item, decoder: decoder, startFrame: frame)
            if abs(decoder.sampleRate - lock.withLock({ ringRate })) > 0.5 {
                guard prepareOutput(forRate: decoder.sampleRate) else {
                    // Paused above, so say so instead of looking like it still plays.
                    wantsToPlay = false
                    publishStatus()
                    emit(.failed(entryID: item.entryID, message: "No audio output is available."))
                    return
                }
            }
            load(track)
            lastStartedEntry = item.entryID
            if wasPlaying {
                pausedAt = nil
            } else {
                pausedAt = (item: item, frame: frame)
            }
            waitForPreroll()
            if wasPlaying {
                startPlayback(.fadeIn)
            }
            publishStatus()
            DebugLog.log("Seek to \(Format.time(seconds)) in \(item.name): \(milliseconds(since: started)) ms")
        } catch {
            DebugLog.log("Seek failed in \(item.url.lastPathComponent): \(error.localizedDescription)")
            emit(.failed(entryID: item.entryID, message: error.localizedDescription))
        }
    }

    private func stopInternal() {
        wantsToPlay = false
        fadeOutAndPause()
        engine.stop()
        clearPipeline()
        lastStartedEntry = nil
        pausedAt = nil
        drainedSince = nil
        publishStatus()
    }

    private func finish() {
        wantsToPlay = false
        engine.pause()
        renderContext?.send(.hold)
        drainedSince = nil
        publishStatus()
        DebugLog.log("Queue finished")
        emit(.finished)
    }

    /// The song after the current one is the wrong one now: drop it if it hasn't started.
    private func reconsiderUpcoming() {
        lock.withLock {
            guard let ring, !segments.isEmpty else { return }
            let read = ring.framesRead
            let margin = Int64(ringRate * 0.3)
            let audibleIndex = segments.lastIndex(where: { $0.ringStart <= read }) ?? 0
            let audible = segments[audibleIndex]
            if audibleIndex + 1 < segments.count {
                let next = segments[audibleIndex + 1]
                guard next.ringStart > read + margin else { return }
                ring.truncate(to: next.ringStart)
                segments.removeSubrange((audibleIndex + 1)...)
            } else if current == nil {
                // Fully decoded, and nothing (or a song at another rate) follows yet.
                let boundary = pending?.boundary ?? endOfStream ?? ring.framesWritten
                guard boundary > read + margin else { return }
            } else {
                // Still decoding the current song; the next one is picked when it ends.
                return
            }
            current = nil
            pending = nil
            endOfStream = nil
            ring.setProducerFinished(false)
            needsNextAfter = audible.item
            generation += 1
        }
        wake.signal()
    }

    // MARK: Output device and graph (control queue)

    /// Binds the Mac's current output, sets its sample rate for `rate` and makes sure the
    /// graph runs at `rate`. Returns false when there's no output at all.
    @discardableResult
    private func prepareOutput(forRate rate: Double) -> Bool {
        let lastUID = UserDefaults.standard.string(forKey: Self.lastDeviceKey)
        guard let resolved = CoreAudioHAL.resolveOutputDevice(lastUsedUID: lastUID) else {
            DebugLog.log("No output device found")
            return false
        }
        if resolved.id != deviceID {
            // Graph and device changes happen with the engine fully stopped, not just paused.
            engine.stop()
            bind(resolved.id, how: resolved.how)
        }
        configureDeviceRate(for: rate)
        let graphRate = lock.withLock { ringRate }
        if sourceNode == nil || abs(graphRate - rate) > 0.5 {
            engine.stop()
            rebuildGraph(rate: rate)
        }
        return true
    }

    private func bind(_ device: AudioDeviceID, how: String) {
        do {
            try engine.outputNode.auAudioUnit.setDeviceID(device)
        } catch {
            DebugLog.log("Couldn't route audio to device \(device): \(error.localizedDescription)")
        }
        deviceID = device
        deviceName = CoreAudioHAL.name(of: device)
        if let uid = CoreAudioHAL.uid(of: device) {
            UserDefaults.standard.set(uid, forKey: Self.lastDeviceKey)
        }
        watchDataSource(of: device)
        DebugLog.log("Output: \(deviceName) (\(how)), now at \(Format.sampleRate(CoreAudioHAL.nominalSampleRate(of: device)))")
    }

    private func configureDeviceRate(for rate: Double) {
        guard deviceID != 0, rate > 0 else { return }
        let current = CoreAudioHAL.nominalSampleRate(of: deviceID)
        let target = Self.bestDeviceRate(for: rate, supported: CoreAudioHAL.availableSampleRates(of: deviceID), current: current)
        deviceRateNote = nil
        if abs(target - current) > 0.5 {
            let others = Self.otherAppsUsingOutput(deviceID)
            if !others.isEmpty {
                // A call or a video is using this output right now. Changing its rate would
                // interrupt that app, so this song is converted instead.
                let who = others.count == 1 ? others[0] : "\(others[0]) and \(others.count - 1) more"
                deviceRateNote = "\(who) is using \(deviceName), so this song is converted to \(Format.sampleRate(current))."
                DebugLog.log(deviceRateNote ?? "")
                return
            }
            engine.stop()
            if originalRates[deviceID] == nil {
                originalRates[deviceID] = current
            }
            let started = DispatchTime.now()
            if CoreAudioHAL.setNominalSampleRate(target, of: deviceID) {
                DebugLog.log("\(deviceName): \(Format.sampleRate(current)) → \(Format.sampleRate(target)) in \(milliseconds(since: started)) ms")
                // Make the output unit pick up the new hardware format.
                try? engine.outputNode.auAudioUnit.setDeviceID(deviceID)
                rateSettle = (until: .now() + .seconds(3), baseline: configurationChanges.load(ordering: .acquiring))
            }
        }
        let now = CoreAudioHAL.nominalSampleRate(of: deviceID)
        if abs(now - rate) > 0.5 && deviceRateNote == nil {
            deviceRateNote = "\(deviceName) can't run at \(Format.sampleRate(rate)), so this song is converted to \(Format.sampleRate(now))."
        }
    }

    /// Other apps playing through the device, by name. FlacDeck's own playback never counts.
    /// On a Mac that can't list audio processes, falls back to Core Audio's "running somewhere" flag.
    private static func otherAppsUsingOutput(_ device: AudioDeviceID) -> [String] {
        if let names = CoreAudioHAL.otherAppsPlaying(on: device) {
            return names
        }
        let busy = CoreAudioHAL.isRunningSomewhere(device) && !CoreAudioHAL.isRunningInThisApp(device)
        return busy ? ["Another app"] : []
    }

    /// The song's own rate when the device supports it; otherwise the closest rate above it,
    /// preferring an exact multiple (44.1 → 88.2). A song faster than the device's top rate
    /// goes to the highest rate of its own family (176.4 → 88.2).
    static func bestDeviceRate(for rate: Double, supported: [Double], current: Double) -> Double {
        guard !supported.isEmpty else { return current }
        if let exact = supported.first(where: { abs($0 - rate) < 0.5 }) {
            return exact
        }
        let higher = supported.filter { $0 > rate }.sorted()
        if let multiple = higher.first(where: { $0.truncatingRemainder(dividingBy: rate) < 0.5 }) {
            return multiple
        }
        if let above = higher.first {
            return above
        }
        // Faster than the device can go: the highest rate of the same family (176.4 → 88.2,
        // 192 → 96), so the conversion is a clean 2:1, or else the highest rate there is.
        let sameFamily = supported.filter { rate.truncatingRemainder(dividingBy: $0) < 0.5 }
        return sameFamily.max() ?? supported.max() ?? current
    }

    private func rebuildGraph(rate: Double) {
        if let old = sourceNode {
            engine.disconnectNodeOutput(old)
            engine.detach(old)
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2) else { return }
        let newRing = PCMRingBuffer(capacity: Int(rate * 4))
        let context = RenderContext(ring: newRing, sampleRate: rate)
        context.setVolume(volume)
        let node = AVAudioSourceNode(format: format) { isSilence, _, frameCount, buffers in
            context.render(frameCount: Int(frameCount), buffers: buffers, isSilence: isSilence)
        }
        engine.attach(node)
        engine.connect(node, to: engine.outputNode, format: format)
        sourceNode = node
        renderContext = context
        underrunsLogged = 0
        lock.withLock {
            generation += 1
            ring = newRing
            ringRate = rate
            current = nil
            segments = []
            needsNextAfter = nil
            pending = nil
            endOfStream = nil
        }
        engine.prepare()
        DebugLog.log("Audio graph now runs at \(Format.sampleRate(rate))")
    }

    /// Starts the output with `request` (.unity for a song's first sample, .fadeIn otherwise).
    /// Right after FlacDeck changes the device's sample rate, Core Audio reconfigures the engine
    /// once more shortly after it starts. Until that has happened the output plays silence,
    /// so the song doesn't start, cut out and start again.
    private func startPlayback(_ request: RenderContext.Request) {
        guard let settle = rateSettle, DispatchTime.now() < settle.until else {
            rateSettle = nil
            renderContext?.send(request)
            startEngine()
            return
        }
        rateSettle = nil
        renderContext?.send(.hold)
        startEngine()
        let started = DispatchTime.now()
        let deadline = started + .milliseconds(500)
        while configurationChanges.load(ordering: .acquiring) == settle.baseline && DispatchTime.now() < deadline {
            usleep(2_000)
        }
        if configurationChanges.load(ordering: .acquiring) != settle.baseline {
            if !engine.isRunning {
                engine.prepare()
                startEngine()
            }
            DebugLog.log("Output reconfigured for the new rate after \(milliseconds(since: started)) ms")
        } else {
            DebugLog.log("No reconfiguration after the rate change in \(milliseconds(since: started)) ms")
        }
        renderContext?.send(request)
    }

    private func startEngine() {
        guard !engine.isRunning else { return }
        do {
            try engine.start()
            let rate = lock.withLock { ringRate }
            let latency = max(0, engine.outputNode.presentationLatency)
            latencyFrames = Int64(latency * rate)
            DebugLog.log("Output started, latency \(Int(latency * 1000)) ms")
        } catch {
            DebugLog.log("Output start failed: \(error.localizedDescription)")
            wantsToPlay = false
            if let entry = lock.withLock({ segments.first?.item.entryID }) {
                emit(.failed(entryID: entry, message: "Couldn't start the audio output: \(error.localizedDescription)"))
            }
        }
    }

    private func fadeOutAndPause() {
        guard engine.isRunning else { return }
        if let context = renderContext, !context.isSilent {
            context.send(.fadeOut)
            let deadline = DispatchTime.now() + .milliseconds(80)
            while !context.isSilent && DispatchTime.now() < deadline {
                usleep(1_000)
            }
        }
        engine.pause()
    }

    private func restoreDeviceRates() {
        for (device, rate) in originalRates where CoreAudioHAL.isAlive(device) {
            if abs(CoreAudioHAL.nominalSampleRate(of: device) - rate) > 0.5 {
                CoreAudioHAL.setNominalSampleRate(rate, of: device)
                DebugLog.log("Put \(CoreAudioHAL.name(of: device)) back to \(Format.sampleRate(rate))")
            }
        }
        originalRates.removeAll()
    }

    // MARK: Device changes (control queue)

    private func installListeners() {
        var defaultOutput = CoreAudioHAL.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(CoreAudioHAL.systemObject, &defaultOutput, control) { [weak self] _, _ in
            self?.outputDeviceChanged(reason: "Mac output changed")
        }
        var devices = CoreAudioHAL.address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(CoreAudioHAL.systemObject, &devices, control) { [weak self] _, _ in
            self?.outputDeviceChanged(reason: "Devices changed")
        }
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.configurationChanges.wrappingIncrement(by: 1, ordering: .releasing)
            self.control.async { self.engineConfigurationChanged() }
        }
    }

    private func outputDeviceChanged(reason: String) {
        // Nothing bound yet: the next play() picks the output.
        guard deviceID != 0 else { return }
        let lastUID = UserDefaults.standard.string(forKey: Self.lastDeviceKey)
        guard let resolved = CoreAudioHAL.resolveOutputDevice(lastUsedUID: lastUID), resolved.id != deviceID else { return }
        let previous = deviceID
        let previousStillThere = CoreAudioHAL.outputDevices().contains(previous) && CoreAudioHAL.isAlive(previous)
        DebugLog.log("\(reason): \(deviceName) → \(CoreAudioHAL.name(of: resolved.id))")

        let wasPlaying = wantsToPlay
        let heard = audiblePosition()
        fadeOutAndPause()
        engine.stop()
        bind(resolved.id, how: resolved.how)
        let rate = lock.withLock { ringRate }
        if rate > 0 {
            configureDeviceRate(for: rate)
        }
        engine.prepare()

        guard wasPlaying, let heard else {
            publishStatus()
            return
        }
        if previousStillThere {
            // Switched by hand to another output: carry on there from what was heard.
            startItem(heard.item, at: .frame(heard.frame))
        } else {
            // The output went away (unplugged, disconnected): pause instead of suddenly
            // playing out loud somewhere else.
            wantsToPlay = false
            pausedAt = heard
            publishStatus()
            DebugLog.log("Paused because \(CoreAudioHAL.name(of: previous)) went away")
            emit(.pausedForOutputChange)
        }
    }

    private func engineConfigurationChanged() {
        DebugLog.log("Audio engine configuration changed (running: \(engine.isRunning))")
        let lastUID = UserDefaults.standard.string(forKey: Self.lastDeviceKey)
        if let resolved = CoreAudioHAL.resolveOutputDevice(lastUsedUID: lastUID), resolved.id != deviceID, deviceID != 0 {
            outputDeviceChanged(reason: "Engine configuration changed")
            return
        }
        if wantsToPlay && !engine.isRunning {
            engine.prepare()
            renderContext?.send(.fadeIn)
            startEngine()
        }
    }

    /// Wired headphones on the built-in output show up as a change of data source, not of device.
    private func watchDataSource(of device: AudioDeviceID) {
        var address = CoreAudioHAL.address(kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput)
        if dataSourceDevice != 0, let block = dataSourceBlock {
            AudioObjectRemovePropertyListenerBlock(dataSourceDevice, &address, control, block)
        }
        dataSourceDevice = 0
        dataSourceBlock = nil
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.dataSourceChanged()
        }
        if AudioObjectAddPropertyListenerBlock(device, &address, control, block) == noErr {
            dataSourceDevice = device
            dataSourceBlock = block
            lastDataSource = CoreAudioHAL.outputDataSource(of: device)
        }
    }

    private func dataSourceChanged() {
        let source = CoreAudioHAL.outputDataSource(of: deviceID)
        defer { lastDataSource = source }
        if lastDataSource == Self.headphonesDataSource, source != Self.headphonesDataSource, wantsToPlay {
            DebugLog.log("Headphones unplugged, pausing")
            pauseInternal()
            emit(.pausedForOutputChange)
        }
    }

    // MARK: Pipeline helpers

    private func load(_ track: EngineTrack) {
        lock.withLock {
            generation += 1
            ring?.reset()
            current = track
            segments = [EngineSegment(item: track.item, ringStart: 0, fileStart: track.startFrame,
                                      sampleRate: track.decoder.sampleRate, lengthFrames: track.decoder.lengthFrames)]
            needsNextAfter = nil
            pending = nil
            endOfStream = nil
        }
        drainedSince = nil
        wake.signal()
    }

    private func clearPipeline() {
        lock.withLock {
            generation += 1
            ring?.reset()
            current = nil
            segments = []
            needsNextAfter = nil
            pending = nil
            endOfStream = nil
        }
    }

    private func waitForPreroll() {
        let (ring, rate) = lock.withLock { (self.ring, ringRate) }
        guard let ring, rate > 0 else { return }
        let target = Int(rate * 0.25)
        let deadline = DispatchTime.now() + .milliseconds(600)
        wake.signal()
        while ring.availableToRead < target && !ring.isProducerFinished && DispatchTime.now() < deadline {
            usleep(2_000)
        }
    }

    /// The song being heard and the file frame being heard.
    private func audiblePosition() -> (item: PlaybackItem, frame: Int64)? {
        lock.withLock {
            guard let ring, !segments.isEmpty else { return nil }
            let audible = max(0, ring.framesRead - latencyFrames)
            let segment = segments.last(where: { $0.ringStart <= audible }) ?? segments[0]
            let frame = segment.fileStart + max(0, audible - segment.ringStart)
            return (item: segment.item, frame: min(frame, segment.lengthFrames))
        }
    }

    // MARK: Ticking (control queue, 15 times a second)

    private func startTicking() {
        let timer = DispatchSource.makeTimerSource(queue: control)
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        tickTimer = timer
        updateTickRate()
        timer.resume()
    }

    /// Ticks 15 times a second while playing (song changes, draining, status) and once a
    /// second otherwise, so an idle FlacDeck barely wakes the Mac.
    private func updateTickRate() {
        guard let tickTimer else { return }
        let interval: DispatchTimeInterval = wantsToPlay ? .milliseconds(66) : .seconds(1)
        let leeway: DispatchTimeInterval = wantsToPlay ? .milliseconds(5) : .milliseconds(250)
        tickTimer.schedule(deadline: .now() + interval, repeating: interval, leeway: leeway)
    }

    private enum Drain {
        case rateSwitch(EnginePendingSwitch)
        case end
    }

    private func tick() {
        var startedItem: PlaybackItem?
        var drained: Drain?
        lock.withLock {
            guard let ring, !segments.isEmpty else { return }
            let read = ring.framesRead
            let audible = max(0, read - latencyFrames)
            if let index = segments.lastIndex(where: { $0.ringStart <= audible }), index > 0 {
                segments.removeFirst(index)
            }
            let segment = segments[0]
            if segment.item.entryID != lastStartedEntry && audible >= segment.ringStart {
                startedItem = segment.item
            }
            if segments.count == 1 {
                if let pending, read >= pending.boundary {
                    drained = .rateSwitch(pending)
                } else if let endOfStream, read >= endOfStream {
                    drained = .end
                }
            }
        }

        if let startedItem {
            lastStartedEntry = startedItem.entryID
            DebugLog.log("Now playing: \(startedItem.name)")
            emit(.started(entryID: startedItem.entryID))
        }

        // The ring has run dry at a song boundary; wait until the output has played what it
        // still holds, then switch rate or finish.
        if let drained, wantsToPlay {
            if drainedSince == nil {
                drainedSince = .now()
            }
            let rate = lock.withLock { ringRate }
            let waited = Double(DispatchTime.now().uptimeNanoseconds - (drainedSince?.uptimeNanoseconds ?? 0)) / 1e9
            if waited >= Double(latencyFrames) / max(rate, 1) + 0.03 {
                drainedSince = nil
                switch drained {
                case .rateSwitch(let pendingSwitch): performRateSwitch(pendingSwitch)
                case .end: finish()
                }
            }
        } else {
            drainedSince = nil
        }

        if let context = renderContext {
            let dropouts = context.underrunFrames.load(ordering: .relaxed)
            if dropouts > underrunsLogged {
                DebugLog.log("Dropout: \(dropouts - underrunsLogged) frames of silence (decoder fell behind)")
                underrunsLogged = dropouts
            }
        }
        publishStatus()
    }

    private func performRateSwitch(_ pendingSwitch: EnginePendingSwitch) {
        let started = DispatchTime.now()
        let rate = pendingSwitch.track.decoder.sampleRate
        engine.stop()
        guard prepareOutput(forRate: rate) else {
            finish()
            return
        }
        load(pendingSwitch.track)
        waitForPreroll()
        startPlayback(.unity)
        publishStatus()
        DebugLog.log("Switched to \(Format.sampleRate(rate)) for \(pendingSwitch.track.item.name) in \(milliseconds(since: started)) ms")
    }

    private func publishStatus() {
        var status = EngineStatus()
        lock.withLock {
            if let ring, let segment = segments.first {
                let audible = max(segment.ringStart, ring.framesRead - latencyFrames)
                let frame = segment.fileStart + (audible - segment.ringStart)
                status.entryID = segment.item.entryID
                status.duration = Double(segment.lengthFrames) / segment.sampleRate
                status.position = min(Double(frame) / segment.sampleRate, status.duration)
                status.streamSampleRate = segment.sampleRate
            }
        }
        status.isPlaying = wantsToPlay
        status.deviceName = deviceName
        status.deviceSampleRate = deviceID != 0 ? CoreAudioHAL.nominalSampleRate(of: deviceID) : 0
        status.rateNote = deviceRateNote
        statusLock.withLock { currentStatus = status }
    }

    // MARK: Decoder thread

    private func decodeLoop() {
        let chunk: AVAudioFrameCount = 4096
        var scratch: AVAudioPCMBuffer?
        while true {
            lock.lock()
            let ring = self.ring
            let track = self.current
            let generation = self.generation
            let nextAfter = self.needsNextAfter
            lock.unlock()

            if track == nil, let nextAfter {
                openNext(after: nextAfter, generation: generation)
                continue
            }
            // Nothing to decode: new work always signals `wake`, so sleep long.
            guard let ring, let track else {
                _ = wake.wait(timeout: .now() + .seconds(1))
                continue
            }
            // The ring holds 4 seconds, so topping it up 4 times a second is plenty.
            if ring.availableToWrite < Int(chunk) {
                _ = wake.wait(timeout: .now() + .milliseconds(250))
                continue
            }

            let format = track.decoder.processingFormat
            if scratch == nil || scratch?.format != format {
                scratch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)
            }
            guard let buffer = scratch else {
                _ = wake.wait(timeout: .now() + .milliseconds(50))
                continue
            }

            var frames = 0
            var failure: String?
            do {
                frames = try track.decoder.read(into: buffer, frames: chunk)
            } catch {
                failure = error.localizedDescription
            }

            lock.lock()
            guard self.generation == generation, self.current === track else {
                lock.unlock()
                continue
            }
            if frames > 0, let channels = buffer.floatChannelData {
                let left = channels[0]
                let right = buffer.format.channelCount > 1 ? channels[1] : channels[0]
                var written = 0
                while written < frames {
                    let count = ring.write(left: left + written, right: right + written, count: frames - written)
                    if count == 0 { break }
                    written += count
                }
                lock.unlock()
            } else {
                self.current = nil
                self.needsNextAfter = track.item
                lock.unlock()
                if let failure {
                    DebugLog.log("Decode error in \(track.item.url.lastPathComponent): \(failure)")
                    emit(.failed(entryID: track.item.entryID, message: failure))
                }
            }
        }
    }

    /// The current song is fully decoded: open whatever comes next.
    private func openNext(after item: PlaybackItem, generation: Int) {
        var reference = item
        var opened: EngineTrack?
        for _ in 0..<20 {
            guard let candidate = provider?.item(after: reference.entryID) else { break }
            do {
                let decoder = try DecoderFactory.open(candidate.url)
                opened = EngineTrack(item: candidate, decoder: decoder, startFrame: 0)
                break
            } catch {
                DebugLog.log("Skipping \(candidate.url.lastPathComponent): \(error.localizedDescription)")
                emit(.failed(entryID: candidate.entryID, message: error.localizedDescription))
                reference = candidate
            }
        }

        lock.lock()
        defer { lock.unlock() }
        guard self.generation == generation, current == nil, needsNextAfter?.entryID == item.entryID, let ring else { return }
        needsNextAfter = nil
        let boundary = ring.framesWritten
        guard let opened else {
            endOfStream = boundary
            ring.setProducerFinished(true)
            return
        }
        if abs(opened.decoder.sampleRate - ringRate) < 0.5 {
            current = opened
            segments.append(EngineSegment(item: opened.item, ringStart: boundary, fileStart: 0,
                                          sampleRate: opened.decoder.sampleRate, lengthFrames: opened.decoder.lengthFrames))
        } else {
            pending = EnginePendingSwitch(track: opened, boundary: boundary)
            ring.setProducerFinished(true)
        }
    }

    // MARK: Small helpers

    private func emit(_ event: EngineEvent) {
        guard let handler = onEvent else { return }
        DispatchQueue.main.async {
            handler(event)
        }
    }

    private func milliseconds(since start: DispatchTime) -> Int {
        Int((DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000)
    }
}

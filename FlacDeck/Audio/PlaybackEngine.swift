import AVFoundation
import AppKit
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
    /// The song's own bit depth (0 for MP3 and AAC), for the note when the output has fewer bits.
    var bitDepth = 0
    /// The part of the file to play, for a song of a CUE sheet.
    var cue: CuePart?
    /// For crossfade, nil when the song's tags don't say.
    var place: AlbumPlace?
    /// What FlacDeck measured, for a song without ReplayGain tags.
    var scanned: ReplayGain?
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
    /// Bits the output keeps: 16, 24 or 32 (0 when unknown).
    var outputBits = 0
    /// FlacDeck has the output to itself (exclusive mode).
    var isExclusive = false
    /// Another app plays through the same output right now ("Safari"), nil when none does.
    var sharedWith: String?
    /// Set when the output can't play the song untouched (rate, bit depth or exclusive mode), with the reason.
    var rateNote: String?
    /// The rate the output is being switched to right now, for "Switching to 96 kHz…". Nil
    /// the rest of the time.
    var switchingToRate: Double?
    /// ReplayGain is on (Settings → Playback), and what it does to the song: nil when the song
    /// has no ReplayGain tags and plays as it is.
    var replayGainMode = ReplayGainMode.off
    var replayGain: ReplayGain.Applied?
    /// The equalizer is on and changes the music.
    var isEqualized = false
}

/// Why the output can't do what a song needs.
nonisolated enum OutputLimit: Equatable, Sendable {
    /// Other apps are playing through it, so FlacDeck leaves its settings alone.
    case otherApps(String)
    /// The device can't do it.
    case device
    /// The device was asked and didn't switch.
    case refused
}

// MARK: - Internal bookkeeping

/// A file being decoded.
nonisolated final class EngineTrack: @unchecked Sendable {
    let item: PlaybackItem
    let decoder: AudioDecoder
    let startFrame: Int64
    /// What ReplayGain does to it, nil when that's off or the file has no tags for it.
    let replayGain: ReplayGain.Applied?
    let gain: SongGain
    /// The song before it, fading out over its start.
    var fade: Crossfade?
    /// The frame where the next song starts fading in, decided for `fadeVersion` of what's next.
    var fadeAt = Int64.max
    var fadeVersion = -1

    init(item: PlaybackItem, decoder: AudioDecoder, startFrame: Int64, replayGain: ReplayGain.Applied?, factor: Float? = nil) {
        self.item = item
        self.decoder = decoder
        self.startFrame = startFrame
        self.replayGain = replayGain
        gain = SongGain(factor ?? replayGain?.factor ?? 1)
    }
}

/// Where a song's samples start in the ring buffer.
nonisolated struct EngineSegment {
    let item: PlaybackItem
    let ringStart: Int64
    let fileStart: Int64
    let sampleRate: Double
    let lengthFrames: Int64
    var replayGain: ReplayGain.Applied?
    /// The song before it was cut off here to fade out over this one.
    var fadedTail: FadedTail?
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
    /// What each output had before FlacDeck changed it, by device UID, kept on disk until it's
    /// put back. If FlacDeck crashes or is force quit, the next quit still puts it back.
    private static let settingsToPutBackKey = "outputSettingsToPutBack"
    private static let headphonesDataSource: UInt32 = 0x6864_706E // 'hdpn'

    // Control-queue state.
    private let control = DispatchQueue(label: "com.engineeredbyankit.flacdeck.engine", qos: .userInitiated)
    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private var renderContext: RenderContext?
    private var deviceID: AudioDeviceID = 0
    private var deviceName = ""
    /// Why the output isn't at the current song's rate, and the rate it runs at instead.
    private var rateLimit: (limit: OutputLimit, songRate: Double, outputRate: Double)?
    /// The rate the output is being switched to, from the moment FlacDeck asks for it until
    /// the song starts (startPlayback). The pause in between is the DAC changing rate.
    private var switchingToRate: Double?
    /// Bits the output keeps now, and why it doesn't keep more.
    private var outputBits = 0
    private var bitsLimit: OutputLimit?
    /// Settings → Sound → Exclusive mode.
    private var exclusiveMode = false
    /// Settings → Sound → Silence after a rate change, in seconds (0 is off).
    private var rateChangeSilence: Double = 0
    /// The device FlacDeck has to itself (hog mode), 0 when none.
    private var hoggedDevice: AudioDeviceID = 0
    /// It was the Mac's output when FlacDeck took it, so macOS points the Mac's output back to it after.
    private var hoggedWasMacOutput = false
    /// The output picked in FlacDeck, nil to play through the Mac's output.
    private var chosenOutputUID: String?
    /// Why exclusive mode isn't on for this output right now.
    private var exclusiveNote: String?
    /// Other apps playing through the output, checked about once a second while playing.
    private var sharedWith: String?
    private var sharedCheckedAt = DispatchTime(uptimeNanoseconds: 0)
    /// Since when no other app plays through the output, while the song is still converted (or
    /// exclusive mode is off) because one did. See outputMayBeFree.
    private var freeSince: DispatchTime?
    /// Exclusive mode is on, but another app was playing when FlacDeck wanted the output.
    private var exclusiveWaits = false
    private var wantsToPlay = false {
        didSet {
            if wantsToPlay != oldValue { updateTickRate() }
        }
    }
    private var latencyFrames: Int64 = 0
    /// The listener's volume (control queue), kept for each new audio graph.
    private var volume: Float = 1
    /// Settings → Equalizer, kept for each new audio graph.
    private var equalizer = EqualizerSettings()
    private var lastStartedEntry: UUID?
    private var pausedAt: (item: PlaybackItem, frame: Int64)?
    private var drainedSince: DispatchTime?
    /// Each output's sample rate and format before FlacDeck first changed them, put back at quit.
    private var originalSettings: [AudioDeviceID: (rate: Double, stream: AudioStreamID?, format: AudioStreamBasicDescription?)] = [:]
    private var tickTimer: DispatchSourceTimer?
    private var underrunsLogged = 0
    private var dataSourceDevice: AudioDeviceID = 0
    private var dataSourceBlock: AudioObjectPropertyListenerBlock?
    private var lastDataSource: UInt32?
    /// Set when FlacDeck changes the device's sample rate. The next start waits for Core Audio
    /// to reconfigure the engine before it lets sound through (see startPlayback).
    private var rateSettle: (until: DispatchTime, baseline: Int)?
    /// Set when FlacDeck took the output for itself (exclusive mode): macOS then moves the Mac's
    /// output elsewhere and Core Audio reconfigures FlacDeck's output once or twice after it
    /// starts. The next start plays silence until that's over (see startPlayback).
    private var exclusiveSettle = false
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
    /// Settings → Playback → ReplayGain, for the songs opened from now on.
    private var replayGainMode = ReplayGainMode.off
    /// Settings → Playback → Crossfade, in seconds. 0 is off.
    private var crossfade: Double = 0
    /// Counts changes to what plays next, so a fade decided on before one is decided again.
    private var upcomingVersion = 0
    /// Set with `needsNextAfter`: that song faded out too early, so the rest of it comes first.
    private var resumeTail: FadedTail?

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
            // After a crash or a force quit, outputs FlacDeck changed are still changed: they
            // go back when FlacDeck quits this time.
            for uid in (AppDefaults.store.dictionary(forKey: Self.settingsToPutBackKey) ?? [:]).keys {
                if let device = CoreAudioHAL.device(forUID: uid) {
                    self.adoptSettingsToPutBack(of: device)
                }
            }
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

    /// Settings → Equalizer. Heard right away.
    func setEqualizer(_ settings: EqualizerSettings) {
        control.async {
            self.equalizer = settings
            self.renderContext?.setEqualizer(settings)
            self.publishStatus()
        }
    }

    /// Stops playback, gives the output back (exclusive mode) and puts every output back at the
    /// sample rate and bit depth it had before FlacDeck changed them.
    func shutdown() {
        control.sync {
            self.stopInternal()
            self.restoreDeviceSettings()
        }
    }

    /// Plays through the output with this UID, whatever the Mac's output is, or through the Mac's
    /// output again (nil). A song that's playing carries on there. While the picked output isn't
    /// connected, FlacDeck uses the Mac's.
    func setOutput(_ uid: String?) {
        control.async {
            guard self.chosenOutputUID != uid else { return }
            self.chosenOutputUID = uid
            DebugLog.log("Output picked: \(uid ?? "the Mac's output")")
            // Nothing bound yet: the next play() picks the output.
            guard self.deviceID != 0 else { return }
            let held = self.holdsExclusive(self.deviceID)
            let wasPlaying = self.wantsToPlay
            let heard = self.audiblePosition()
            if held {
                // Give the output back first: until then the Mac's output points elsewhere.
                self.fadeOutAndPause()
                self.engine.stop()
                self.releaseExclusive()
            }
            let before = self.deviceID
            self.outputDeviceChanged(reason: "Output picked")
            if held, self.deviceID == before, wasPlaying, let heard {
                self.startItem(heard.item, at: .frame(heard.frame))
            }
        }
    }

    /// Settings → Sound → Silence after a rate change. Used from the next rate change on.
    func setRateChangeSilence(_ seconds: Double) {
        control.async {
            self.rateChangeSilence = min(max(seconds, 0), 2)
        }
    }

    /// Settings → Playback → ReplayGain. The song that's playing changes right away: it's picked
    /// up again at the same spot with its new gain, unless that's the gain it has.
    func setReplayGain(_ mode: ReplayGainMode) {
        control.async {
            guard self.lock.withLock({ self.replayGainMode }) != mode else { return }
            self.lock.withLock { self.replayGainMode = mode }
            DebugLog.log("ReplayGain: \(mode.title)")
            if let heard = self.audiblePosition(), let segment = self.lock.withLock({ self.segments.first }) {
                let next = self.replayGain(for: heard.item)
                if (next?.factor ?? 1) != (segment.replayGain?.factor ?? 1) {
                    self.seekInternal(to: Double(heard.frame) / segment.sampleRate)
                } else {
                    self.lock.withLock {
                        if !self.segments.isEmpty { self.segments[0].replayGain = next }
                    }
                    // The song decoded ahead still has the old gain.
                    self.reconsiderUpcoming()
                }
            }
            self.publishStatus()
        }
    }

    /// Settings → Playback → Crossfade, in seconds (0 is off). From the next song change on.
    func setCrossfade(_ seconds: Double) {
        control.async {
            let seconds = min(max(seconds, 0), 12)
            guard self.lock.withLock({ self.crossfade }) != seconds else { return }
            self.lock.withLock { self.crossfade = seconds }
            self.reconsiderUpcoming()
        }
    }

    /// What ReplayGain does to a song: its tags are read right here, from the file. One
    /// without them uses what FlacDeck measured (Settings → Playback → Scan).
    private func replayGain(for item: PlaybackItem) -> ReplayGain.Applied? {
        let mode = lock.withLock { replayGainMode }
        guard mode != .off else { return nil }
        let tagged = ReplayGain.tagged(url: item.url, cue: item.cue)
        return (tagged.hasGain ? tagged : item.scanned ?? tagged).applied(mode)
    }

    /// Settings → Sound → Exclusive mode. Takes effect right away when a song is playing.
    func setExclusiveMode(_ enabled: Bool) {
        control.async {
            guard self.exclusiveMode != enabled else { return }
            self.exclusiveMode = enabled
            if enabled {
                if self.wantsToPlay && self.deviceID != 0 {
                    self.updateExclusive(others: Self.otherAppsUsingOutput(self.deviceID))
                }
            } else {
                self.releaseExclusive()
                self.exclusiveNote = nil
            }
            self.publishStatus()
        }
    }

    /// A drive is about to be ejected: stops and closes the song open from inside `prefix`, so
    /// the eject goes through. True when one was open there. Waits until it's closed.
    func releaseFiles(under prefix: String) -> Bool {
        control.sync {
            var decoders: [WeakDecoder] = []
            do {
                let open = self.lock.withLock { [self.current, self.current?.fade?.tail, self.pending?.track].compactMap { $0 } }
                guard open.contains(where: { $0.item.url.path(percentEncoded: false).hasPrefix(prefix) }) else { return false }
                decoders = open.map { WeakDecoder(decoder: $0.decoder) }
            }
            self.stopInternal()
            // The decoder thread can still be in the middle of a read for a moment.
            let deadline = DispatchTime.now() + .milliseconds(500)
            while decoders.contains(where: { $0.decoder != nil }) && DispatchTime.now() < deadline {
                usleep(2_000)
            }
            DebugLog.log("Closed the song on \(prefix) so the drive can be ejected")
            return true
        }
    }

    func diagnostics(_ completion: @escaping @Sendable ([String]) -> Void) {
        control.async {
            var lines: [String] = []
            let status = self.status
            lines.append("engine running: \(self.engine.isRunning), wants to play: \(self.wantsToPlay)")
            lines.append("output: \(self.deviceName) at \(Format.sampleRate(status.deviceSampleRate)), stream \(Format.sampleRate(status.streamSampleRate)), \(status.outputBits)-bit, exclusive \(status.isExclusive), output unit on \(CoreAudioHAL.name(of: self.engine.outputNode.auAudioUnit.deviceID))")
            lines.append("ReplayGain: \(status.replayGainMode.title)" + (status.replayGain.map { ", \(String(format: "%+.2f", $0.decibels)) dB\($0.isLimited ? " (limited so it doesn't clip)" : "")" } ?? ", samples as they are"))
            lines.append("equalizer: " + (self.equalizer.isActive ? "on, \(String(format: "%.2f", self.equalizer.headroom(sampleRate: status.streamSampleRate))) dB turned down for room" : "off"))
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
                let bits = context.outputBitsForDither
                lines.append("FlacDeck's volume: \(self.volume)" + (self.volume < 1 ? (bits > 0 ? ", dithered to \(bits)-bit" : ", no dither (the output takes floats or 32 bits, nothing is cut off)") : ", samples untouched"))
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
            let decoder = try DecoderFactory.open(item)
            var frame: Int64
            switch position {
            case .seconds(let seconds): frame = Int64(seconds * decoder.sampleRate)
            case .frame(let value): frame = value
            }
            frame = max(0, min(frame, max(decoder.lengthFrames - 1, 0)))
            if frame > 0 {
                try decoder.seek(to: frame)
            }
            track = EngineTrack(item: item, decoder: decoder, startFrame: frame, replayGain: replayGain(for: item))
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
        // Paused: other apps can use the output again.
        releaseExclusive()
        publishStatus()
    }

    private func resumeInternal() {
        guard !wantsToPlay else { return }
        resumeOnOutput()
    }

    /// Gets the output ready for the paused song and plays on from there.
    private func resumeOnOutput() {
        let rate = lock.withLock { segments.isEmpty ? 0 : ringRate }
        guard rate > 0 else { return }
        let previousDevice = deviceID
        guard prepareOutput(forRate: rate) else {
            if wantsToPlay {
                wantsToPlay = false
                publishStatus()
                emit(.pausedForOutputChange)
            }
            return
        }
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
            let decoder = try DecoderFactory.open(item)
            let frame = max(0, min(Int64(seconds * decoder.sampleRate), max(decoder.lengthFrames - 1, 0)))
            try decoder.seek(to: frame)
            let track = EngineTrack(item: item, decoder: decoder, startFrame: frame, replayGain: replayGain(for: item))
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
        releaseExclusive()
        clearPipeline()
        lastStartedEntry = nil
        pausedAt = nil
        drainedSince = nil
        publishStatus()
    }

    private func finish() {
        wantsToPlay = false
        engine.pause()
        releaseExclusive()
        renderContext?.send(.hold)
        drainedSince = nil
        publishStatus()
        DebugLog.log("Queue finished")
        emit(.finished)
    }

    /// The song after the current one is the wrong one now: drop it if it hasn't started.
    private func reconsiderUpcoming() {
        lock.withLock {
            upcomingVersion += 1
            guard let ring, !segments.isEmpty else { return }
            let read = ring.framesRead
            let margin = Int64(ringRate * 0.3)
            let audibleIndex = segments.lastIndex(where: { $0.ringStart <= read }) ?? 0
            let audible = segments[audibleIndex]
            var tail: FadedTail?
            if audibleIndex + 1 < segments.count {
                let next = segments[audibleIndex + 1]
                guard next.ringStart > read + margin else { return }
                ring.truncate(to: next.ringStart)
                tail = next.fadedTail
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
            resumeTail = tail
            generation += 1
        }
        wake.signal()
    }

    // MARK: Output device and graph (control queue)

    /// Binds the output picked in FlacDeck or the Mac's current one, sets its sample rate for `rate` and makes sure the
    /// graph runs at `rate`. Returns false when there's no output at all.
    @discardableResult
    private func prepareOutput(forRate rate: Double) -> Bool {
        // While FlacDeck has its output to itself, the Mac's output points to another device:
        // FlacDeck stays where it is.
        if !holdsExclusive(deviceID) {
            let lastUID = AppDefaults.store.string(forKey: Self.lastDeviceKey)
            guard let resolved = CoreAudioHAL.resolveOutputDevice(chosenUID: chosenOutputUID, lastUsedUID: lastUID) else {
                DebugLog.log("No output device found")
                return false
            }
            if resolved.id != deviceID {
                // Graph and device changes happen with the engine fully stopped, not just paused.
                engine.stop()
                releaseExclusive()
                bind(resolved.id, how: resolved.how)
            }
        }
        configureDevice(for: rate)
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
            AppDefaults.store.set(uid, forKey: Self.lastDeviceKey)
        }
        watchDataSource(of: device)
        DebugLog.log("Output: \(deviceName) (\(how)), now at \(Format.sampleRate(CoreAudioHAL.nominalSampleRate(of: device)))")
    }

    /// Gets the output ready for a song at `rate`: exclusive mode when it's on, the song's
    /// sample rate, and the most bits the output has at that rate. Nothing is changed while
    /// another app plays through the output (a call, a video): that would interrupt it.
    private func configureDevice(for rate: Double) {
        guard deviceID != 0, rate > 0 else { return }
        adoptSettingsToPutBack(of: deviceID)
        let others = Self.otherAppsUsingOutput(deviceID)
        updateExclusive(others: others)
        configureRate(rate, others: others)
        configureBitDepth(others: others)
        sharedWith = others.isEmpty ? nil : Self.who(others)
        sharedCheckedAt = .now()
        // The dither (FlacDeck's own volume below 100%) works at the bits the output keeps.
        renderContext?.setOutputBits(outputDitherBits())
    }

    /// The bit depth turned-down samples are dithered to: the output's, when it takes whole
    /// numbers (16 or 24 bits, what DACs take). 0, no dither, for an output that takes floats
    /// (the Mac's speakers) or isn't known: nothing is cut off there.
    private func outputDitherBits() -> Int {
        guard deviceID != 0, let stream = CoreAudioHAL.firstOutputStream(of: deviceID),
              let format = CoreAudioHAL.physicalFormat(of: stream),
              format.mFormatID == kAudioFormatLinearPCM, !CoreAudioHAL.isFloat(format) else { return 0 }
        return Int(format.mBitsPerChannel)
    }

    private func configureRate(_ rate: Double, others: [String]) {
        let current = CoreAudioHAL.nominalSampleRate(of: deviceID)
        let target = Self.bestDeviceRate(for: rate, supported: CoreAudioHAL.availableSampleRates(of: deviceID), current: current)
        rateLimit = nil
        if abs(target - current) > 0.5 {
            if !others.isEmpty {
                // A call or a video is using this output right now. Changing its rate would
                // interrupt that app, so this song is converted instead.
                rateLimit = (.otherApps(Self.who(others)), rate, current)
                DebugLog.log("\(Self.who(others)) is using \(deviceName), so the song is converted to \(Format.sampleRate(current))")
                return
            }
            engine.stop()
            rememberOriginalSettings(of: deviceID)
            // Now Playing says why the music pauses for a moment.
            switchingToRate = target
            publishStatus()
            let started = DispatchTime.now()
            if CoreAudioHAL.setNominalSampleRate(target, of: deviceID) {
                DebugLog.log("\(deviceName): \(Format.sampleRate(current)) → \(Format.sampleRate(target)) in \(milliseconds(since: started)) ms")
                // Make the output unit pick up the new hardware format.
                try? engine.outputNode.auAudioUnit.setDeviceID(deviceID)
                rateSettle = (until: .now() + .seconds(3), baseline: configurationChanges.load(ordering: .acquiring))
            }
        }
        let now = CoreAudioHAL.nominalSampleRate(of: deviceID)
        if abs(now - rate) > 0.5 {
            rateLimit = (.device, rate, now)
        }
    }

    /// Puts the output at the most bits it has at its current rate (24 or 32), so 24-bit songs
    /// keep every bit. The output's format before goes back at quit.
    private func configureBitDepth(others: [String]) {
        outputBits = 0
        bitsLimit = nil
        guard let stream = CoreAudioHAL.firstOutputStream(of: deviceID),
              let current = CoreAudioHAL.physicalFormat(of: stream) else { return }
        outputBits = CoreAudioHAL.resolution(of: current)
        let rate = CoreAudioHAL.nominalSampleRate(of: deviceID)
        guard let best = CoreAudioHAL.bestPhysicalFormat(at: rate, current: current,
                                                         available: CoreAudioHAL.availablePhysicalFormats(of: stream)),
              CoreAudioHAL.resolution(of: best) > outputBits else {
            bitsLimit = .device
            return
        }
        guard others.isEmpty else {
            bitsLimit = .otherApps(Self.who(others))
            return
        }
        engine.stop()
        rememberOriginalSettings(of: deviceID)
        let started = DispatchTime.now()
        if CoreAudioHAL.setPhysicalFormat(best, of: stream) {
            DebugLog.log("\(deviceName): \(CoreAudioHAL.describe(current)) → \(CoreAudioHAL.describe(best)) in \(milliseconds(since: started)) ms")
            try? engine.outputNode.auAudioUnit.setDeviceID(deviceID)
            rateSettle = (until: .now() + .seconds(3), baseline: configurationChanges.load(ordering: .acquiring))
        } else {
            bitsLimit = .refused
        }
        if let now = CoreAudioHAL.physicalFormat(of: stream) {
            outputBits = CoreAudioHAL.resolution(of: now)
        }
    }

    private func rememberOriginalSettings(of device: AudioDeviceID) {
        guard originalSettings[device] == nil else { return }
        let stream = CoreAudioHAL.firstOutputStream(of: device)
        var rate = CoreAudioHAL.nominalSampleRate(of: device)
        var format = stream.flatMap { CoreAudioHAL.physicalFormat(of: $0) }
        if let uid = CoreAudioHAL.uid(of: device) {
            var saved = AppDefaults.store.dictionary(forKey: Self.settingsToPutBackKey) ?? [:]
            if let entry = saved[uid] as? [String: Any], let savedRate = entry["rate"] as? Double {
                // FlacDeck didn't get to put this output back last time: what it had before
                // then is what goes back.
                rate = savedRate
                if stream != nil, let data = entry["format"] as? Data, let savedFormat = Self.format(from: data) {
                    format = savedFormat
                }
                DebugLog.log("\(CoreAudioHAL.name(of: device)) wasn't put back last time: it goes back to \(format.map(CoreAudioHAL.describe) ?? Format.sampleRate(rate)) when FlacDeck quits")
            } else {
                var entry: [String: Any] = ["rate": rate]
                if let format {
                    entry["format"] = Self.data(of: format)
                }
                saved[uid] = entry
                AppDefaults.store.set(saved, forKey: Self.settingsToPutBackKey)
            }
        }
        originalSettings[device] = (rate, stream, format)
    }

    /// An output that wasn't put back last time (a crash, a force quit, or it was unplugged)
    /// goes back at quit even if FlacDeck doesn't change it this time.
    private func adoptSettingsToPutBack(of device: AudioDeviceID) {
        guard originalSettings[device] == nil, let uid = CoreAudioHAL.uid(of: device),
              let saved = AppDefaults.store.dictionary(forKey: Self.settingsToPutBackKey), saved[uid] != nil else { return }
        rememberOriginalSettings(of: device)
    }

    private static func data(of format: AudioStreamBasicDescription) -> Data {
        withUnsafeBytes(of: format) { Data($0) }
    }

    private static func format(from data: Data) -> AudioStreamBasicDescription? {
        guard data.count == MemoryLayout<AudioStreamBasicDescription>.size else { return nil }
        return data.withUnsafeBytes { $0.loadUnaligned(as: AudioStreamBasicDescription.self) }
    }

    // MARK: Exclusive mode (control queue)

    /// Takes the output for FlacDeck alone (hog mode) when exclusive mode is on and no other
    /// app is playing through it, or gives it back when exclusive mode is off. While FlacDeck
    /// has it, macOS moves the Mac's output (other apps, alerts, the volume keys) to another
    /// device, like the Mac's speakers, and back when FlacDeck lets go.
    private func updateExclusive(others: [String]) {
        exclusiveNote = nil
        exclusiveWaits = false
        guard exclusiveMode, deviceID != 0 else {
            releaseExclusive()
            return
        }
        if hoggedDevice == deviceID {
            return
        }
        releaseExclusive()
        guard CoreAudioHAL.canHog(deviceID) else {
            exclusiveNote = "\(deviceName) can't be used in exclusive mode."
            return
        }
        guard others.isEmpty else {
            exclusiveNote = "\(Self.who(others)) is playing through \(deviceName), so FlacDeck shares it."
            exclusiveWaits = true
            return
        }
        let me = getpid()
        let owner = CoreAudioHAL.hogModeOwner(of: deviceID)
        if owner == me {
            hoggedDevice = deviceID
            return
        }
        if let owner, owner != -1 {
            let app = NSRunningApplication(processIdentifier: owner)?.localizedName ?? "Another app"
            exclusiveNote = "\(app) has \(deviceName) to itself, so FlacDeck can't."
            return
        }
        let wasMacOutput = CoreAudioHAL.defaultOutputDevice() == deviceID
        if CoreAudioHAL.toggleHogMode(of: deviceID) == me {
            hoggedWasMacOutput = wasMacOutput
            hoggedDevice = deviceID
            if !engine.isRunning {
                exclusiveSettle = true
            }
            DebugLog.log("Exclusive mode: \(deviceName) is FlacDeck's alone")
        } else {
            exclusiveNote = "\(deviceName) can't be used in exclusive mode."
        }
    }

    /// Lets other apps use the output again.
    private func releaseExclusive() {
        guard hoggedDevice != 0 else { return }
        let device = hoggedDevice
        hoggedDevice = 0
        guard CoreAudioHAL.isAlive(device), CoreAudioHAL.hogModeOwner(of: device) == getpid() else { return }
        let movedAway = hoggedWasMacOutput && CoreAudioHAL.defaultOutputDevice() != device
        CoreAudioHAL.toggleHogMode(of: device)
        guard movedAway else {
            DebugLog.log("Exclusive mode: gave \(CoreAudioHAL.name(of: device)) back")
            return
        }
        // macOS points the Mac's output back to this device a moment later. Wait for that, so a
        // quick resume doesn't find the other device as the Mac's output.
        let started = DispatchTime.now()
        let deadline = started + .milliseconds(1000)
        while CoreAudioHAL.defaultOutputDevice() != device && DispatchTime.now() < deadline {
            usleep(5_000)
        }
        let back = CoreAudioHAL.defaultOutputDevice() == device
        DebugLog.log("Exclusive mode: gave \(CoreAudioHAL.name(of: device)) back, Mac output "
            + (back ? "back on it after \(milliseconds(since: started)) ms" : "still \(CoreAudioHAL.name(of: CoreAudioHAL.defaultOutputDevice()))"))
    }

    /// FlacDeck has `device` to itself right now.
    private func holdsExclusive(_ device: AudioDeviceID) -> Bool {
        device != 0 && hoggedDevice == device && CoreAudioHAL.isAlive(device)
    }

    private static func who(_ apps: [String]) -> String {
        apps.count == 1 ? apps[0] : "\(apps[0]) and \(apps.count - 1) more"
    }

    /// The note under the song in Now Playing when the output can't play it untouched: the
    /// rate, the bit depth, and exclusive mode when it's on but couldn't be had.
    private func outputNote(songBits: Int) -> String? {
        var sentences: [String] = []
        let bitsShort = songBits > 0 && outputBits > 0 && songBits > outputBits
        let rateText = rateLimit.map { Format.sampleRate($0.outputRate) }
        let bitsText = "\(outputBits)-bit"
        switch (rateLimit?.limit, bitsShort ? bitsLimit ?? .device : nil) {
        case (.otherApps(let who)?, .otherApps?):
            sentences.append("\(who) is using \(deviceName), so this song is converted to \(rateText ?? "") and \(bitsText).")
        case (.device?, .device?):
            sentences.append("\(deviceName) can't run at \(Format.sampleRate(rateLimit?.songRate ?? 0)) or play \(songBits)-bit, so this song is converted to \(rateText ?? "") and \(bitsText).")
        case (let rate, let bits):
            if let rate, let rateLimit {
                switch rate {
                case .otherApps(let who):
                    sentences.append("\(who) is using \(deviceName), so this song is converted to \(rateText ?? "").")
                case .device, .refused:
                    sentences.append("\(deviceName) can't run at \(Format.sampleRate(rateLimit.songRate)), so this song is converted to \(rateText ?? "").")
                }
            }
            if let bits {
                switch bits {
                case .otherApps(let who):
                    sentences.append("\(who) is using \(deviceName), so this song is converted to \(bitsText).")
                case .device:
                    sentences.append("\(deviceName) can't play \(songBits)-bit, so this song is converted to \(bitsText).")
                case .refused:
                    sentences.append("\(deviceName) didn't switch to \(songBits)-bit, so this song is converted to \(bitsText).")
                }
            }
        }
        if exclusiveMode, let exclusiveNote, !(sentences.first?.contains(" is using ") ?? false) {
            sentences.append(exclusiveNote)
        }
        // An app that picked this output by hand can still play through it in exclusive mode.
        if exclusiveMode, holdsExclusive(deviceID), let sharedWith {
            sentences.append("\(sharedWith) is also playing through \(deviceName).")
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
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
        context.setOutputBits(outputDitherBits())
        // Also when it's off, so turning it on later glides in.
        context.setEqualizer(equalizer)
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
    /// so the song doesn't start, cut out and start again. With Settings → Sound → Silence after
    /// a rate change, the silence then lasts that long after the output (re)started, for DACs
    /// that need a moment to lock to the new rate.
    private func startPlayback(_ request: RenderContext.Request) {
        let rateBaseline = rateSettle.flatMap { DispatchTime.now() < $0.until ? $0.baseline : nil }
        let exclusive = exclusiveSettle
        rateSettle = nil
        exclusiveSettle = false
        guard rateBaseline != nil || exclusive else {
            renderContext?.send(request)
            startEngine()
            switchingToRate = nil
            return
        }
        renderContext?.send(.hold)
        // After a rate change, count from before the change (its reconfiguration can already be
        // underway). After taking the output, count from the start: it comes after that.
        let baseline = exclusive ? configurationChanges.load(ordering: .acquiring) : (rateBaseline ?? 0)
        startEngine()
        let started = DispatchTime.now()
        var lastStart = started
        // A rate change brings one reconfiguration; exclusive mode can bring two (macOS moving
        // the Mac's output away, then the engine following it), so it waits until things stay quiet.
        // Taking the output with no rate change brings none, or macOS moving the Mac's output away
        // about 170 ms in (both measured): 300 ms without one is enough.
        let deadline = started + .milliseconds(exclusive ? 900 : 500)
        let firstChangeDeadline = started + .milliseconds(exclusive && rateBaseline == nil ? 300 : (exclusive ? 900 : 500))
        let quiet: UInt64 = 150_000_000
        var seen = baseline
        var lastChange = started
        var reconfigured = 0
        while DispatchTime.now() < deadline {
            let count = configurationChanges.load(ordering: .acquiring)
            if count != seen {
                seen = count
                lastChange = .now()
                reconfigured += 1
                if !engine.isRunning {
                    engine.prepare()
                    startEngine()
                    lastStart = .now()
                }
                if !exclusive {
                    break
                }
            }
            if reconfigured > 0 && DispatchTime.now().uptimeNanoseconds > lastChange.uptimeNanoseconds + quiet {
                break
            }
            if reconfigured == 0 && DispatchTime.now() >= firstChangeDeadline {
                break
            }
            usleep(2_000)
        }
        if !engine.isRunning {
            engine.prepare()
            startEngine()
            lastStart = .now()
        }
        let settled = milliseconds(since: started)
        // The silence the DAC gets after a rate change, counted from when the output last started.
        if rateBaseline != nil, rateChangeSilence > 0 {
            let until = lastStart.uptimeNanoseconds + UInt64(rateChangeSilence * 1_000_000_000)
            let now = DispatchTime.now().uptimeNanoseconds
            if now < until {
                usleep(useconds_t((until - now) / 1_000))
            }
        }
        let silence = rateBaseline != nil && rateChangeSilence > 0 ? ", song after \(milliseconds(since: started)) ms (silence setting \(rateChangeSilence) s)" : ""
        DebugLog.log((reconfigured > 0
            ? "Output reconfigured \(reconfigured)× in \(settled) ms\(exclusive ? " after taking it for FlacDeck" : " for the new rate")"
            : "No reconfiguration in \(settled) ms") + silence)
        renderContext?.send(request)
        switchingToRate = nil
    }

    private func startEngine() {
        guard !engine.isRunning else { return }
        // After Core Audio reconfigures the output, AVAudioEngine can fall back to the Mac's
        // output. In exclusive mode that's another device (macOS moved its output away from
        // FlacDeck's), so bind FlacDeck's device again before starting.
        let unitDevice = engine.outputNode.auAudioUnit.deviceID
        if deviceID != 0, unitDevice != deviceID {
            do {
                try engine.outputNode.auAudioUnit.setDeviceID(deviceID)
                DebugLog.log("Output unit was on \(CoreAudioHAL.name(of: unitDevice)), back on \(deviceName)")
            } catch {
                DebugLog.log("Couldn't put the output unit back on \(deviceName): \(error.localizedDescription)")
            }
        }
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

    /// Puts every output back to the sample rate and bit depth it had before FlacDeck first
    /// changed them.
    private func restoreDeviceSettings() {
        var saved = AppDefaults.store.dictionary(forKey: Self.settingsToPutBackKey) ?? [:]
        for (device, original) in originalSettings where CoreAudioHAL.isAlive(device) {
            if let uid = CoreAudioHAL.uid(of: device) {
                saved[uid] = nil
            }
            let name = CoreAudioHAL.name(of: device)
            if let stream = original.stream, let format = original.format,
               let now = CoreAudioHAL.physicalFormat(of: stream), !CoreAudioHAL.sameFormat(now, format) {
                if CoreAudioHAL.setPhysicalFormat(format, of: stream) {
                    DebugLog.log("Put \(name) back to \(CoreAudioHAL.describe(format))")
                }
            }
            if abs(CoreAudioHAL.nominalSampleRate(of: device) - original.rate) > 0.5 {
                CoreAudioHAL.setNominalSampleRate(original.rate, of: device)
                DebugLog.log("Put \(name) back to \(Format.sampleRate(original.rate))")
            }
        }
        originalSettings.removeAll()
        // An output that's unplugged right now keeps its entry, for the next time it's used.
        if saved.isEmpty {
            AppDefaults.store.removeObject(forKey: Self.settingsToPutBackKey)
        } else {
            AppDefaults.store.set(saved, forKey: Self.settingsToPutBackKey)
        }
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
        // Taking the output for itself (exclusive mode) makes macOS point the Mac's output
        // elsewhere: FlacDeck stays. If its output went away, it isn't held anymore and the
        // code below pauses.
        if holdsExclusive(deviceID) && CoreAudioHAL.outputDevices().contains(deviceID) {
            DebugLog.log("\(reason) while \(deviceName) is FlacDeck's alone: staying on it")
            return
        }
        let lastUID = AppDefaults.store.string(forKey: Self.lastDeviceKey)
        guard let resolved = CoreAudioHAL.resolveOutputDevice(chosenUID: chosenOutputUID, lastUsedUID: lastUID), resolved.id != deviceID else { return }
        let previous = deviceID
        let previousStillThere = CoreAudioHAL.outputDevices().contains(previous) && CoreAudioHAL.isAlive(previous)
        DebugLog.log("\(reason): \(deviceName) → \(CoreAudioHAL.name(of: resolved.id))")

        let wasPlaying = wantsToPlay
        let heard = audiblePosition()
        fadeOutAndPause()
        engine.stop()
        releaseExclusive()
        bind(resolved.id, how: resolved.how)
        let rate = lock.withLock { ringRate }
        if rate > 0 {
            configureDevice(for: rate)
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
        let lastUID = AppDefaults.store.string(forKey: Self.lastDeviceKey)
        if let resolved = CoreAudioHAL.resolveOutputDevice(chosenUID: chosenOutputUID, lastUsedUID: lastUID), resolved.id != deviceID, deviceID != 0,
           !holdsExclusive(deviceID) {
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
                                      sampleRate: track.decoder.sampleRate, lengthFrames: track.decoder.lengthFrames,
                                      replayGain: track.replayGain)]
            needsNextAfter = nil
            resumeTail = nil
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
            resumeTail = nil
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
        // A tick only runs once a rate switch is over, song started or not.
        switchingToRate = nil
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

        if wantsToPlay || isLimitedByOthers, deviceID != 0, DispatchTime.now().uptimeNanoseconds > sharedCheckedAt.uptimeNanoseconds + 900_000_000 {
            sharedCheckedAt = .now()
            let others = Self.otherAppsUsingOutput(deviceID)
            let now = others.isEmpty ? nil : Self.who(others)
            if now != sharedWith {
                sharedWith = now
                DebugLog.log(now.map { "\($0) is playing through \(deviceName) too" } ?? "No other app is playing through \(deviceName)")
            }
            if isLimitedByOthers {
                outputMayBeFree(others: others)
            } else {
                freeSince = nil
            }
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

    /// The song is converted, or exclusive mode isn't on, only because another app was playing.
    private var isLimitedByOthers: Bool {
        if case .otherApps? = rateLimit?.limit { return true }
        if case .otherApps? = bitsLimit { return true }
        return exclusiveWaits
    }

    /// Checked once a second while another app keeps the output from doing what the song needs.
    /// When that app has been quiet for a few seconds (not just between two alert sounds), the
    /// output goes to the song's own rate and bits and the music carries on from the same spot.
    private func outputMayBeFree(others: [String]) {
        guard others.isEmpty else {
            freeSince = nil
            // Another app than before: the note names the one that's playing now.
            let who = Self.who(others)
            if case .otherApps? = rateLimit?.limit { rateLimit?.limit = .otherApps(who) }
            if case .otherApps? = bitsLimit { bitsLimit = .otherApps(who) }
            if exclusiveWaits { exclusiveNote = "\(who) is playing through \(deviceName), so FlacDeck shares it." }
            return
        }
        guard let since = freeSince else {
            freeSince = .now()
            return
        }
        guard DispatchTime.now().uptimeNanoseconds > since.uptimeNanoseconds + 2_500_000_000 else { return }
        freeSince = nil
        var changesOutput = false
        if case .otherApps? = rateLimit?.limit { changesOutput = true }
        if case .otherApps? = bitsLimit, lock.withLock({ segments.first?.item.bitDepth ?? 0 }) > outputBits { changesOutput = true }
        guard wantsToPlay else {
            // Paused: the note goes, and the next start sets the output. Its bits count as unknown
            // until then, or the note would blame the output for what the other app did.
            if case .otherApps? = rateLimit?.limit { rateLimit = nil }
            if case .otherApps? = bitsLimit {
                bitsLimit = nil
                outputBits = 0
            }
            exclusiveWaits = false
            exclusiveNote = nil
            return
        }
        guard changesOutput, let heard = audiblePosition() else {
            // This song loses nothing. The bits stay on the list for a 24-bit song after it.
            if exclusiveWaits { updateExclusive(others: []) }
            return
        }
        DebugLog.log("\(deviceName) is free again: back to the song's own rate")
        fadeOutAndPause()
        pausedAt = heard
        resumeOnOutput()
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
                status.replayGain = segment.replayGain
            }
            status.replayGainMode = replayGainMode
        }
        status.isPlaying = wantsToPlay
        status.isEqualized = equalizer.isActive
        status.deviceName = deviceName
        status.deviceSampleRate = deviceID != 0 ? CoreAudioHAL.nominalSampleRate(of: deviceID) : 0
        status.outputBits = outputBits
        status.isExclusive = holdsExclusive(deviceID)
        status.sharedWith = sharedWith
        let songBits = lock.withLock { segments.first?.item.bitDepth ?? 0 }
        status.rateNote = outputNote(songBits: songBits)
        status.switchingToRate = switchingToRate
        statusLock.withLock { currentStatus = status }
    }

    // MARK: Decoder thread

    private func decodeLoop() {
        let chunk: AVAudioFrameCount = 4096
        var scratch: AVAudioPCMBuffer?
        let gains = UnsafeMutablePointer<Float>.allocate(capacity: Int(chunk))
        while true {
            lock.lock()
            let ring = self.ring
            let track = self.current
            let generation = self.generation
            let nextAfter = self.needsNextAfter
            let resumeTail = self.resumeTail
            let crossfade = self.crossfade
            let upcoming = self.upcomingVersion
            lock.unlock()

            if track == nil, let nextAfter {
                if let resumeTail {
                    reopen(resumeTail, after: nextAfter, generation: generation)
                } else {
                    openNext(after: nextAfter, generation: generation)
                }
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

            var wanted = chunk
            if crossfade > 0, track.fade.map({ $0.framesLeft <= 0 }) ?? true {
                if track.fadeVersion != upcoming {
                    track.fadeVersion = upcoming
                    // At most half of a short song.
                    let length = track.decoder.lengthFrames
                    track.fadeAt = length - min(Int64(crossfade * track.decoder.sampleRate), length / 2)
                }
                let left = track.fadeAt - track.decoder.position
                if left <= 0, startCrossfade(from: track, generation: generation, upcoming: upcoming, chunk: Int(chunk)) {
                    continue
                }
                if left > 0 {
                    wanted = AVAudioFrameCount(min(Int64(wanted), left))
                }
            }
            if let fade = track.fade, fade.framesLeft > 0 {
                wanted = AVAudioFrameCount(min(Int64(wanted), fade.framesLeft))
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
                frames = try track.decoder.read(into: buffer, frames: wanted)
            } catch {
                failure = error.localizedDescription
            }
            let gainBefore = track.gain.loweredTo
            if frames > 0, let channels = buffer.floatChannelData {
                track.gain.fill(gains, left: channels[0], right: buffer.format.channelCount > 1 ? channels[1] : channels[0], count: frames)
            }
            let mixed = track.fade.flatMap { $0.isOver ? nil : $0 }
            if frames > 0, let mixed, let channels = buffer.floatChannelData {
                mixed.mix(newLeft: channels[0], newRight: buffer.format.channelCount > 1 ? channels[1] : channels[0], gains: gains, count: frames)
            }
            if let lowered = track.gain.loweredTo, lowered != gainBefore {
                DebugLog.log("ReplayGain: \(track.item.name) is louder than its tags say, turned down to \(String(format: "%.2f", 20 * log10(lowered))) dB so it doesn't clip")
            }

            lock.lock()
            guard self.generation == generation, self.current === track else {
                lock.unlock()
                continue
            }
            if frames > 0, let channels = buffer.floatChannelData {
                let left = mixed?.left ?? channels[0]
                let right = mixed?.right ?? (buffer.format.channelCount > 1 ? channels[1] : channels[0])
                if let mixed, mixed.framesLeft <= 0 {
                    mixed.releaseTail()
                }
                var written = 0
                while written < frames {
                    let count = ring.write(left: left + written, right: right + written, gains: gains + written, count: frames - written)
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

    /// The song reached the point where the next one fades in: starts that one, with the rest
    /// of this one mixed into it. False when they don't fade, or not yet.
    private func startCrossfade(from track: EngineTrack, generation: Int, upcoming: Int, chunk: Int) -> Bool {
        let rate = track.decoder.sampleRate
        let left = track.decoder.lengthFrames - track.decoder.position
        let shortest = Int64(Crossfade.shortest * rate)
        track.fadeAt = .max
        guard left >= shortest, let candidate = provider?.item(after: track.item.entryID) else { return false }
        if let place = track.item.place, let next = candidate.place, place.isFollowed(by: next) { return false }
        // One that can't be opened, or at another rate, is left to openNext at the end.
        guard let decoder = try? DecoderFactory.open(candidate), abs(decoder.sampleRate - rate) < 0.5 else { return false }
        let frames = min(left, decoder.lengthFrames / 2)
        guard frames >= shortest else { return false }
        guard frames == left else {
            // The next song is a short one, so its fade is shorter and starts later.
            track.fadeAt = track.decoder.lengthFrames - frames
            return false
        }
        let next = EngineTrack(item: candidate, decoder: decoder, startFrame: 0, replayGain: replayGain(for: candidate))
        next.fade = Crossfade(from: track, frames: frames, capacity: chunk)
        let tail = FadedTail(item: track.item, frame: track.decoder.position, gain: track.gain.factor)
        return lock.withLock {
            // Something changed meanwhile: look again.
            guard self.generation == generation, current === track, upcomingVersion == upcoming, let ring else { return true }
            current = next
            segments.append(EngineSegment(item: candidate, ringStart: ring.framesWritten, fileStart: 0, sampleRate: rate,
                                          lengthFrames: decoder.lengthFrames, replayGain: next.replayGain, fadedTail: tail))
            DebugLog.log("Crossfade: \(track.item.name) into \(candidate.name) over \(String(format: "%.2f", Double(frames) / rate)) s")
            return true
        }
    }

    /// The rest of a song whose fade into the next one was dropped before it was heard.
    private func reopen(_ tail: FadedTail, after item: PlaybackItem, generation: Int) {
        var track: EngineTrack?
        if let decoder = try? DecoderFactory.open(tail.item), (try? decoder.seek(to: tail.frame)) != nil {
            track = EngineTrack(item: tail.item, decoder: decoder, startFrame: tail.frame, replayGain: replayGain(for: tail.item), factor: tail.gain)
        }
        lock.withLock {
            guard self.generation == generation, current == nil, needsNextAfter?.entryID == item.entryID else { return }
            resumeTail = nil
            // Its segment is still there, so only the decoding goes on.
            if let track {
                needsNextAfter = nil
                current = track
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
                let decoder = try DecoderFactory.open(candidate)
                opened = EngineTrack(item: candidate, decoder: decoder, startFrame: 0, replayGain: replayGain(for: candidate))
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
                                          sampleRate: opened.decoder.sampleRate, lengthFrames: opened.decoder.lengthFrames,
                                          replayGain: opened.replayGain))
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

/// A decoder that can go away, to see when the decoder thread has let go of it.
nonisolated struct WeakDecoder {
    weak var decoder: AudioDecoder?
}

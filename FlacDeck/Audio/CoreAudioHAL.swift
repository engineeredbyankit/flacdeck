import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// Small, synchronous wrappers around the Core Audio hardware (HAL) API.
/// FlacDeck never changes which device is the Mac's output; it only reads it and, when a
/// song needs it, sets the device's sample rate and bit depth. In exclusive mode it also
/// takes the device for itself while it plays (hog mode).
nonisolated enum CoreAudioHAL {
    static let systemObject = AudioObjectID(kAudioObjectSystemObject)

    static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    // MARK: - Generic getters

    static func scalar<T: FixedWidthInteger>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                             scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var addr = address(selector, scope: scope)
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        let status = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    static func objectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                           scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var addr = address(selector, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    // MARK: - Devices

    /// The Mac's current output ("dOut"). 0 when Core Audio can't say.
    static func defaultOutputDevice() -> AudioDeviceID {
        scalar(systemObject, kAudioHardwarePropertyDefaultOutputDevice) ?? 0
    }

    /// The output used for alerts and sound effects ("sOut").
    static func defaultSystemOutputDevice() -> AudioDeviceID {
        scalar(systemObject, kAudioHardwarePropertyDefaultSystemOutputDevice) ?? 0
    }

    static func allDevices() -> [AudioDeviceID] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(systemObject, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func hasOutputStreams(_ device: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput)
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size)
        return status == noErr && size > 0
    }

    /// Real outputs. Leaves out the private "CADefaultDeviceAggregate-…" devices Core Audio
    /// makes for apps that follow the default output.
    static func outputDevices() -> [AudioDeviceID] {
        allDevices().filter { hasOutputStreams($0) && !(uid(of: $0) ?? "").hasPrefix("CADefaultDeviceAggregate") }
    }

    /// The outputs to pick from in FlacDeck: all of them but the ones their driver hides.
    static func outputChoices() -> [OutputChoice] {
        outputDevices().compactMap { device in
            let hidden: UInt32? = scalar(device, kAudioDevicePropertyIsHidden)
            guard hidden != 1, isAlive(device), let uid = uid(of: device) else { return nil }
            return OutputChoice(uid: uid, name: name(of: device))
        }
    }

    /// The output picked in FlacDeck, when it's connected.
    static func chosenOutput(_ uid: String?) -> AudioDeviceID? {
        guard let uid, let device = device(forUID: uid), isAlive(device), outputDevices().contains(device) else { return nil }
        return device
    }

    static func isAlive(_ device: AudioDeviceID) -> Bool {
        guard device != 0 else { return false }
        let alive: UInt32? = scalar(device, kAudioDevicePropertyDeviceIsAlive)
        return alive == 1
    }

    /// True while some app (FlacDeck included) is playing or recording through the device.
    static func isRunningSomewhere(_ device: AudioDeviceID) -> Bool {
        let running: UInt32? = scalar(device, kAudioDevicePropertyDeviceIsRunningSomewhere)
        return (running ?? 0) != 0
    }

    /// True while FlacDeck itself is doing audio I/O on the device.
    static func isRunningInThisApp(_ device: AudioDeviceID) -> Bool {
        let running: UInt32? = scalar(device, kAudioDevicePropertyDeviceIsRunning)
        return (running ?? 0) != 0
    }

    /// The devices inside an aggregate device; empty for a normal device.
    static func activeSubDevices(of device: AudioDeviceID) -> [AudioDeviceID] {
        objectList(device, kAudioAggregateDevicePropertyActiveSubDeviceList)
    }

    /// One entry per other app that is playing sound right now, with the devices it plays to.
    /// nil when Core Audio can't list audio processes.
    static func otherAudioOutputs() -> [(name: String, devices: [AudioDeviceID])]? {
        let processes = objectList(systemObject, kAudioHardwarePropertyProcessObjectList)
        guard !processes.isEmpty else { return nil }
        let ownPID = getpid()
        var result: [(name: String, devices: [AudioDeviceID])] = []
        for process in processes {
            guard let pid: Int32 = scalar(process, kAudioProcessPropertyPID), pid != ownPID else { continue }
            let playing: UInt32 = scalar(process, kAudioProcessPropertyIsRunningOutput) ?? 0
            guard playing != 0 else { continue }
            var devices = objectList(process, kAudioProcessPropertyDevices, scope: kAudioObjectPropertyScopeOutput)
            if devices.isEmpty {
                devices = objectList(process, kAudioProcessPropertyDevices)
            }
            let name = appName(pid: pid, bundleID: string(process, kAudioProcessPropertyBundleID)) ?? "process \(pid)"
            result.append((name, devices))
        }
        return result
    }

    /// The name people know an app by: the app in the Dock that the playing process belongs to.
    /// Apps often play through a helper process ("Claude Helper", "Google Chrome Helper"), so:
    /// - the process itself when it's an app in the Dock ("Music"),
    /// - else the first Dock app among its parent processes (helpers are started by their app),
    /// - else a Dock app whose bundle ID starts the helper's one
    ///   (com.anthropic.claudefordesktop.helper → com.anthropic.claudefordesktop → Claude),
    /// - else the process's own name ("Safari Graphics and Media"), else its bundle ID.
    static func appName(pid: pid_t, bundleID: String?) -> String? {
        let own = pid > 0 ? NSRunningApplication(processIdentifier: pid) : nil
        if let own, own.activationPolicy == .regular, let name = own.localizedName, !name.isEmpty {
            return name
        }
        let bundleID = bundleID?.isEmpty == false ? bundleID : nil
        if let bundleID, let known = AppNames.shared.name(for: bundleID) {
            return known
        }
        var fallback = own?.localizedName.flatMap { $0.isEmpty ? nil : $0 }
        var process = pid
        for _ in 0..<8 {
            guard let parent = parentPID(of: process) else { break }
            if let name = dockAppName(NSRunningApplication(processIdentifier: parent)) {
                // Only Dock apps are kept: the app may not be running yet on the first look.
                if let bundleID { AppNames.shared.remember(name, for: bundleID) }
                return name
            }
            process = parent
        }
        guard let bundleID else { return fallback }
        var id = bundleID
        while true {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            if let name = apps.lazy.compactMap(dockAppName).first {
                AppNames.shared.remember(name, for: bundleID)
                return name
            }
            if fallback == nil, let name = apps.first?.localizedName, !name.isEmpty {
                fallback = name
            }
            guard let dot = id.lastIndex(of: "."), id[..<dot].contains(".") else { break }
            id = String(id[..<dot])
        }
        return fallback ?? bundleID
    }

    /// The app's name when it's an app in the Dock (not a helper or a menu bar app).
    private static func dockAppName(_ app: NSRunningApplication?) -> String? {
        guard let app, app.activationPolicy == .regular, let name = app.localizedName, !name.isEmpty else { return nil }
        return name
    }

    /// The parent of `pid`; nil for processes started by launchd and when it can't be read.
    private static func parentPID(of pid: pid_t) -> pid_t? {
        guard pid > 1 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let parent = pid_t(info.pbi_ppid)
        return parent > 1 ? parent : nil
    }

    /// Other apps playing through `device`, directly or through an aggregate that contains it.
    /// nil when Core Audio can't list audio processes.
    static func otherAppsPlaying(on device: AudioDeviceID) -> [String]? {
        guard let outputs = otherAudioOutputs() else { return nil }
        return outputs.filter { output in
            output.devices.contains(device) || output.devices.contains { activeSubDevices(of: $0).contains(device) }
        }.map(\.name)
    }

    static func uid(of device: AudioDeviceID) -> String? {
        string(device, kAudioDevicePropertyDeviceUID)
    }

    static func name(of device: AudioDeviceID) -> String {
        string(device, kAudioObjectPropertyName) ?? "Output \(device)"
    }

    static func transportType(of device: AudioDeviceID) -> UInt32 {
        scalar(device, kAudioDevicePropertyTransportType) ?? 0
    }

    static func isBuiltIn(_ device: AudioDeviceID) -> Bool {
        transportType(of: device) == kAudioDeviceTransportTypeBuiltIn
    }

    static func device(forUID uid: String) -> AudioDeviceID? {
        outputDevices().first { self.uid(of: $0) == uid }
    }

    /// Output data source of a device, for example 'ispk' (internal speakers) or 'hdpn' (headphones).
    static func outputDataSource(of device: AudioDeviceID) -> UInt32? {
        scalar(device, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput)
    }

    // MARK: - Sample rate

    static func nominalSampleRate(of device: AudioDeviceID) -> Double {
        var addr = address(kAudioDevicePropertyNominalSampleRate)
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &rate)
        return status == noErr ? rate : 0
    }

    /// Every rate the device can run at. Continuous ranges are expanded to the usual audio rates.
    static func availableSampleRates(of device: AudioDeviceID) -> [Double] {
        var addr = address(kAudioDevicePropertyAvailableNominalSampleRates)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &ranges) == noErr else { return [] }
        let common: [Double] = [8000, 11025, 16000, 22050, 32000, 44100, 48000, 88200, 96000,
                                176400, 192000, 352800, 384000, 705600, 768000]
        var rates = Set<Double>()
        for range in ranges {
            if range.mMinimum == range.mMaximum {
                rates.insert(range.mMinimum)
            } else {
                for rate in common where rate >= range.mMinimum && rate <= range.mMaximum {
                    rates.insert(rate)
                }
            }
        }
        return rates.sorted()
    }

    /// Asks the device to run at `rate` and waits (up to 1.5 s) until it reports the new rate.
    @discardableResult
    static func setNominalSampleRate(_ rate: Double, of device: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyNominalSampleRate)
        var value = Float64(rate)
        let status = AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<Float64>.size), &value)
        guard status == noErr else {
            DebugLog.log("Setting \(name(of: device)) to \(rate) Hz failed: \(status)")
            return false
        }
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if abs(nominalSampleRate(of: device) - rate) < 0.5 {
                return true
            }
            usleep(5_000)
        }
        DebugLog.log("\(name(of: device)) did not switch to \(rate) Hz in time")
        return false
    }

    // MARK: - Bit depth (the output stream's physical format)

    /// The device's first output stream, the one the first two channels play through.
    static func firstOutputStream(of device: AudioDeviceID) -> AudioStreamID? {
        objectList(device, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput).first
    }

    /// What the stream sends to the hardware: bits, integer or float, rate.
    static func physicalFormat(of stream: AudioStreamID) -> AudioStreamBasicDescription? {
        var addr = address(kAudioStreamPropertyPhysicalFormat)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(stream, &addr, 0, nil, &size, &format)
        return status == noErr ? format : nil
    }

    static func availablePhysicalFormats(of stream: AudioStreamID) -> [AudioStreamRangedDescription] {
        var addr = address(kAudioStreamPropertyAvailablePhysicalFormats)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(stream, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioStreamRangedDescription>.size
        var formats = [AudioStreamRangedDescription](repeating: AudioStreamRangedDescription(), count: count)
        guard AudioObjectGetPropertyData(stream, &addr, 0, nil, &size, &formats) == noErr else { return [] }
        return Array(formats.prefix(Int(size) / MemoryLayout<AudioStreamRangedDescription>.size))
    }

    /// The bits of a song a format keeps: the bit count for integers, 24 for 32-bit float.
    static func resolution(of format: AudioStreamBasicDescription) -> Int {
        guard format.mFormatID == kAudioFormatLinearPCM else { return 0 }
        if format.mFormatFlags & kAudioFormatFlagIsFloat != 0 {
            return format.mBitsPerChannel >= 64 ? 53 : 24
        }
        return Int(format.mBitsPerChannel)
    }

    static func isFloat(_ format: AudioStreamBasicDescription) -> Bool {
        format.mFormatFlags & kAudioFormatFlagIsFloat != 0
    }

    /// The format with the most bits at `rate`, with the same channels as `current`. Only
    /// plain PCM that other sounds can still be mixed into, the kind Audio MIDI Setup offers.
    /// Integer wins over float with the same bits, and the current format over an equal one.
    static func bestPhysicalFormat(at rate: Double, current: AudioStreamBasicDescription,
                                   available: [AudioStreamRangedDescription]) -> AudioStreamBasicDescription? {
        var best: AudioStreamBasicDescription?
        func score(_ format: AudioStreamBasicDescription) -> (Int, Int, Int) {
            (resolution(of: format), isFloat(format) ? 0 : 1, sameFormat(format, current) ? 1 : 0)
        }
        for ranged in available {
            var format = ranged.mFormat
            guard format.mFormatID == kAudioFormatLinearPCM,
                  format.mFormatFlags & kAudioFormatFlagIsNonMixable == 0,
                  format.mChannelsPerFrame == current.mChannelsPerFrame,
                  rate >= ranged.mSampleRateRange.mMinimum - 0.5,
                  rate <= ranged.mSampleRateRange.mMaximum + 0.5 else { continue }
            format.mSampleRate = rate
            if let chosen = best, score(chosen) >= score(format) {
                continue
            }
            best = format
        }
        return best
    }

    /// Same bits, layout and rate.
    static func sameFormat(_ a: AudioStreamBasicDescription, _ b: AudioStreamBasicDescription) -> Bool {
        a.mFormatID == b.mFormatID && a.mFormatFlags == b.mFormatFlags && a.mBitsPerChannel == b.mBitsPerChannel
            && a.mChannelsPerFrame == b.mChannelsPerFrame && a.mBytesPerFrame == b.mBytesPerFrame
            && abs(a.mSampleRate - b.mSampleRate) < 0.5
    }

    /// Asks the stream for `format` and waits (up to 1.5 s) until it reports it.
    @discardableResult
    static func setPhysicalFormat(_ format: AudioStreamBasicDescription, of stream: AudioStreamID) -> Bool {
        var addr = address(kAudioStreamPropertyPhysicalFormat)
        var value = format
        let status = AudioObjectSetPropertyData(stream, &addr, 0, nil, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &value)
        guard status == noErr else {
            DebugLog.log("Setting stream \(stream) to \(describe(format)) failed: \(status)")
            return false
        }
        let deadline = Date().addingTimeInterval(1.5)
        while Date() < deadline {
            if let now = physicalFormat(of: stream), sameFormat(now, format) {
                return true
            }
            usleep(5_000)
        }
        DebugLog.log("Stream \(stream) did not switch to \(describe(format)) in time")
        return false
    }

    /// "24-bit integer, 96 kHz"
    static func describe(_ format: AudioStreamBasicDescription) -> String {
        "\(format.mBitsPerChannel)-bit \(isFloat(format) ? "float" : "integer"), \(Format.sampleRate(format.mSampleRate))"
    }

    // MARK: - Exclusive access (hog mode)

    /// The process that has the device to itself, or -1 when every app can use it.
    static func hogModeOwner(of device: AudioDeviceID) -> pid_t? {
        scalar(device, kAudioDevicePropertyHogMode)
    }

    static func canHog(_ device: AudioDeviceID) -> Bool {
        var addr = address(kAudioDevicePropertyHogMode)
        var settable: DarwinBoolean = false
        return AudioObjectHasProperty(device, &addr)
            && AudioObjectIsPropertySettable(device, &addr, &settable) == noErr && settable.boolValue
    }

    /// Setting hog mode toggles it: it takes the device when no app has it and gives it back
    /// when this app has it. Returns the owner afterwards (nil if Core Audio refused).
    @discardableResult
    static func toggleHogMode(of device: AudioDeviceID) -> pid_t? {
        var addr = address(kAudioDevicePropertyHogMode)
        var pid = getpid()
        let status = AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<pid_t>.size), &pid)
        guard status == noErr else {
            DebugLog.log("Hog mode on \(name(of: device)) refused: \(status)")
            return nil
        }
        return hogModeOwner(of: device)
    }

    // MARK: - Choosing the output

    /// The device FlacDeck should play to: the Mac's current output, or a sensible fallback
    /// when Core Audio can't report one.
    static func resolveOutputDevice(chosenUID: String?, lastUsedUID: String?) -> (id: AudioDeviceID, how: String)? {
        if let chosen = chosenOutput(chosenUID) { return (chosen, "picked in FlacDeck") }

        let outputs = outputDevices()
        let usable: (AudioDeviceID) -> Bool = { $0 != 0 && outputs.contains($0) && isAlive($0) }

        let current = defaultOutputDevice()
        if usable(current) { return (current, "Mac output") }

        let system = defaultSystemOutputDevice()
        if usable(system) { return (system, "system sound output (Mac output not reported)") }

        if let uid = lastUsedUID, let last = device(forUID: uid), usable(last) {
            return (last, "last used output")
        }
        if let builtIn = outputs.first(where: { isBuiltIn($0) && isAlive($0) }) {
            return (builtIn, "built-in output")
        }
        if let first = outputs.first(where: { isAlive($0) }) {
            return (first, "first available output")
        }
        return nil
    }

    /// One line per output device, for the debug log.
    static func describeOutputs() -> [String] {
        let current = defaultOutputDevice()
        var lines = outputDevices().map { id in
            let rates = availableSampleRates(of: id).map { Format.sampleRate($0) }.joined(separator: ", ")
            let marker = id == current ? "* " : "  "
            let format = firstOutputStream(of: id).flatMap { physicalFormat(of: $0) }.map(describe) ?? "?"
            let hog = hogModeOwner(of: id).map { $0 == -1 ? "shared" : "exclusive to pid \($0)" } ?? "?"
            return "\(marker)\(name(of: id)) [id \(id)] now \(Format.sampleRate(nominalSampleRate(of: id))), \(format), \(hog), supports: \(rates)"
        }
        if let others = otherAudioOutputs() {
            if others.isEmpty {
                lines.append("no other app is playing sound")
            }
            for other in others {
                let devices = other.devices.map { "\(name(of: $0)) [id \($0)]" }.joined(separator: ", ")
                lines.append("also playing: \(other.name) on \(devices.isEmpty ? "unknown output" : devices)")
            }
        } else {
            lines.append("this Mac can't list which apps are playing sound")
        }
        return lines
    }
}

/// App names found for bundle IDs, so the once-a-second check doesn't ask LaunchServices again.
nonisolated final class AppNames: @unchecked Sendable {
    static let shared = AppNames()
    private let lock = NSLock()
    private var names: [String: String] = [:]

    func name(for bundleID: String) -> String? {
        lock.withLock { names[bundleID] }
    }

    func remember(_ name: String, for bundleID: String) {
        lock.withLock { names[bundleID] = name }
    }
}

/// An output to pick in FlacDeck. The UID stays the same when a DAC is unplugged and comes back.
nonisolated struct OutputChoice: Sendable, Equatable, Identifiable {
    let uid: String
    let name: String
    var id: String { uid }
}

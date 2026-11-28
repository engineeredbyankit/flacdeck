import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// Small, synchronous wrappers around the Core Audio hardware (HAL) API.
/// FlacDeck never changes which device is the Mac's output; it only reads it
/// and, when a song needs it, sets the device's sample rate.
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
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName
                ?? string(process, kAudioProcessPropertyBundleID)
                ?? "process \(pid)"
            result.append((name, devices))
        }
        return result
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

    // MARK: - Choosing the output

    /// The device FlacDeck should play to: the Mac's current output, or a sensible fallback
    /// when Core Audio can't report one.
    static func resolveOutputDevice(lastUsedUID: String?) -> (id: AudioDeviceID, how: String)? {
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
            return "\(marker)\(name(of: id)) [id \(id)] now \(Format.sampleRate(nominalSampleRate(of: id))), supports: \(rates)"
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

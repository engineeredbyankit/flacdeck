import AudioToolbox
import CoreAudio
import Foundation

/// The volume macOS has for the output FlacDeck plays through: for the Mac's output, the one the volume keys, the menu bar and
/// Control Center change. FlacDeck's volume bar sets it and follows it, so the bar and the
/// keys always agree and FlacDeck itself sends the music untouched. Some outputs have no
/// volume macOS can change (many USB DACs, HDMI); then the bar is FlacDeck's own volume
/// (PlayerController).
final class OutputVolume {
    /// Called on the main thread when the output's volume or mute changes, or the Mac's
    /// output does.
    var onChange: (() -> Void)?

    /// Called on the main thread when outputs come or go, or the Mac's output changes.
    var onOutputsChange: (() -> Void)?
    /// The output picked in FlacDeck, nil for the Mac's. Its volume is the one the bar shows.
    var chosenUID: String? {
        didSet {
            guard chosenUID != oldValue else { return }
            followOutput()
            onChange?()
        }
    }

    /// The output being followed: the picked one while it's connected, else the Mac's.
    private(set) var device: AudioDeviceID = 0
    private var watched: [(address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []
    private var outputBlock: AudioObjectPropertyListenerBlock?
    /// What FlacDeck set last and when, so the change notice that comes back from it doesn't
    /// move the bar to a rounded value while it's being dragged.
    private var lastSet: (level: Double, at: Date)?

    private static let volumeAddress = CoreAudioHAL.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                            scope: kAudioObjectPropertyScopeOutput)
    private static let muteAddress = CoreAudioHAL.address(kAudioDevicePropertyMute, scope: kAudioObjectPropertyScopeOutput)

    func start() {
        guard outputBlock == nil else { return }
        var address = CoreAudioHAL.address(kAudioHardwarePropertyDefaultOutputDevice)
        let block: AudioObjectPropertyListenerBlock = { @Sendable [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.followOutput()
                self.onChange?()
                self.onOutputsChange?()
            }
        }
        if AudioObjectAddPropertyListenerBlock(CoreAudioHAL.systemObject, &address, .main, block) == noErr {
            outputBlock = block
        }
        var devices = CoreAudioHAL.address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(CoreAudioHAL.systemObject, &devices, .main, block)
        followOutput()
    }

    /// The output's volume, 0 to 1, or nil when macOS can't change it.
    var level: Double? {
        guard canSet(Self.volumeAddress) else { return nil }
        var address = Self.volumeAddress
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return Double(min(max(value, 0), 1))
    }

    var isMuted: Bool {
        var address = Self.muteAddress
        guard device != 0, AudioObjectHasProperty(device, &address) else { return false }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    /// Sets the output's volume. Turning it up from mute unmutes it, as the keys do.
    func setLevel(_ newLevel: Double) {
        guard canSet(Self.volumeAddress) else { return }
        var address = Self.volumeAddress
        var value = Float32(min(max(newLevel, 0), 1))
        lastSet = (Double(value), Date())
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        if value > 0, isMuted {
            setMuted(false)
        }
    }

    /// Mutes or unmutes the output, like the mute key. False when it has no mute.
    @discardableResult
    func setMuted(_ muted: Bool) -> Bool {
        guard canSet(Self.muteAddress) else { return false }
        var address = Self.muteAddress
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    #if DEBUG
    /// Debug command `fixedvolume on`: acts as if the output had no volume macOS can set, so
    /// FlacDeck's own volume can be tried on a DAC that has one. Nothing is written to the device.
    var actsFixedForDebug = false {
        didSet { onChange?() }
    }

    /// Debug commands `macvolume` and `macmute`: changes the output the way the volume and
    /// mute keys would, so FlacDeck sees a change it didn't make.
    func changeFromOutsideForDebug(level: Double? = nil, muted: Bool? = nil) {
        if let level {
            var address = Self.volumeAddress
            var value = Float32(min(max(level, 0), 1))
            AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        }
        if let muted {
            var address = Self.muteAddress
            var value: UInt32 = muted ? 1 : 0
            AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        }
    }
    #endif

    /// True when `level` is FlacDeck's own setting coming back as a change notice.
    func isEcho(of level: Double) -> Bool {
        guard let lastSet, Date().timeIntervalSince(lastSet.at) < 0.5 else { return false }
        return abs(lastSet.level - level) < 0.02
    }

    /// Follows the picked output, or the Mac's. While FlacDeck has its output to itself (exclusive mode),
    /// macOS points the Mac's output at another device; the bar stays with the music.
    func followOutput() {
        if let chosen = CoreAudioHAL.chosenOutput(chosenUID) {
            follow(chosen)
            return
        }
        if device != 0, CoreAudioHAL.hogModeOwner(of: device) == getpid() {
            return
        }
        follow(CoreAudioHAL.defaultOutputDevice())
    }

    private func follow(_ newDevice: AudioDeviceID) {
        guard newDevice != device else { return }
        for item in watched {
            var address = item.address
            AudioObjectRemovePropertyListenerBlock(device, &address, .main, item.block)
        }
        watched.removeAll()
        device = newDevice
        guard newDevice != 0 else { return }
        for address in [Self.volumeAddress, Self.muteAddress] {
            var address = address
            guard AudioObjectHasProperty(newDevice, &address) else { continue }
            let block: AudioObjectPropertyListenerBlock = { @Sendable [weak self] _, _ in
                MainActor.assumeIsolated {
                    self?.onChange?()
                }
            }
            if AudioObjectAddPropertyListenerBlock(newDevice, &address, .main, block) == noErr {
                watched.append((address, block))
            }
        }
        DebugLog.log("Volume: following \(CoreAudioHAL.name(of: newDevice))"
            + (level.map { String(format: ", at %.2f", $0) } ?? ", which has no volume macOS can set"))
    }

    private func canSet(_ address: AudioObjectPropertyAddress) -> Bool {
        #if DEBUG
        if actsFixedForDebug {
            return false
        }
        #endif
        return Self.isSettable(device, address)
    }

    private static func isSettable(_ device: AudioDeviceID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        guard device != 0, AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable.boolValue
    }
}

import DiskArbitration
import Foundation

/// Hears about every drive that's about to be unmounted (Eject in Finder, Disk Utility,
/// diskutil, hdiutil), so FlacDeck can close a song it has open on it first. Without this,
/// ejecting a drive with the playing (or paused) song on it fails with "The disk wasn't
/// ejected because one or more programs may be using it".
///
/// It never stands in the way: every unmount is approved.
nonisolated final class DriveEjectWatcher: @unchecked Sendable {
    private let session: DASession?
    private let onEject: @MainActor (String) -> Void

    init(onEject: @escaping @MainActor (String) -> Void) {
        self.onEject = onEject
        session = DASessionCreate(kCFAllocatorDefault)
        guard let session else {
            DebugLog.log("Couldn't watch for drive ejects")
            return
        }
        let context = Unmanaged.passUnretained(self).toOpaque()
        DARegisterDiskUnmountApprovalCallback(session, nil, { disk, context in
            guard let context,
                  let description = DADiskCopyDescription(disk) as? [String: Any],
                  let volume = description[kDADiskDescriptionVolumePathKey as String] as? URL else { return nil }
            let watcher = Unmanaged<DriveEjectWatcher>.fromOpaque(context).takeUnretainedValue()
            let path = AppPaths.normalized(volume)
            // The session runs on the main run loop, so this is the main thread.
            MainActor.assumeIsolated {
                watcher.onEject(path)
            }
            return nil
        }, context)
        DASessionScheduleWithRunLoop(session, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
    }
}

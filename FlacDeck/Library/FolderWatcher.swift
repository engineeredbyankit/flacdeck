import CoreServices
import Foundation

/// Calls `onChange` (on a background queue) about two seconds after anything changes
/// under a folder: songs added, removed, renamed or edited by another app.
nonisolated final class FolderWatcher: @unchecked Sendable {
    private let path: String
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "com.engineeredbyankit.flacdeck.folderwatch", qos: .utility)
    private var stream: FSEventStreamRef?

    init(path: String, onChange: @escaping @Sendable () -> Void) {
        self.path = path
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    /// False if macOS wouldn't watch the folder.
    @discardableResult
    func start() -> Bool {
        guard stream == nil else { return true }
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue().onChange()
        }
        // IgnoreSelf: files FlacDeck writes itself (lyrics next to songs) don't trigger a rescan.
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagIgnoreSelf)
        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            2.0,
            flags
        ) else {
            DebugLog.log("Couldn't watch \(path) for changes")
            return false
        }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            DebugLog.log("Couldn't start watching \(path) for changes")
            return false
        }
        stream = created
        return true
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        // The stream only holds an unretained pointer to this watcher: let a callback that's
        // already running finish before the watcher can go away.
        queue.sync {}
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

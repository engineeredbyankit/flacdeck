import Foundation

/// One of the music folders in Settings → Library: a folder on the Mac or on a drive.
nonisolated struct MusicFolder: Identifiable, Equatable, Sendable {
    nonisolated enum State: Equatable, Sendable, CustomStringConvertible {
        /// Not looked at yet (right after launch). Its songs count as there until it's checked.
        case checking
        case connected
        /// Not there: a drive that isn't plugged in, or a folder that was moved or renamed.
        case notConnected
        /// There, but macOS doesn't let FlacDeck read it (Privacy & Security → Files & Folders).
        case noAccess

        var description: String {
            switch self {
            case .checking: "checking"
            case .connected: "connected"
            case .notConnected: "not connected"
            case .noAccess: "no access"
            }
        }
    }

    let path: String
    /// "Music", or "Music (SSD1)" when two music folders have the same name.
    var name: String
    var state: State
    /// Songs from this folder in the library, connected or not.
    var songCount = 0

    var id: String { path }
    /// Its songs can play: it's connected, or it hasn't been checked yet.
    var isAvailable: Bool { state == .connected || state == .checking }

    /// True when `path` is this folder or inside it.
    func contains(_ path: String) -> Bool {
        MusicFolder.path(path, isInside: self.path)
    }

    static func path(_ path: String, isInside folder: String) -> Bool {
        path == folder || path.hasPrefix(folder == "/" ? "/" : folder + "/")
    }

    // MARK: Checking a folder

    /// Whether the folder is there and FlacDeck can read it. Quick, but it touches the disk,
    /// so it runs off the main thread. It can wait on macOS's permission prompt for a drive.
    static func check(_ path: String) -> State {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .notConnected
        }
        guard isOnItsOwnDrive(path) else { return .notConnected }
        guard let directory = opendir(path) else {
            return errno == EPERM || errno == EACCES ? .noAccess : .notConnected
        }
        defer { closedir(directory) }
        errno = 0
        if readdir(directory) == nil, errno == EPERM || errno == EACCES {
            return .noAccess
        }
        return .connected
    }

    /// A folder under /Volumes/<name> belongs to the drive mounted there. While that drive
    /// isn't connected, a leftover folder with the same name can sit in /Volumes on the Mac's
    /// own disk (some apps make one); that doesn't count as the drive.
    static func isOnItsOwnDrive(_ path: String) -> Bool {
        let parts = (path as NSString).pathComponents
        guard parts.count >= 3, parts[0] == "/", parts[1] == "Volumes" else { return true }
        let mountPoint = "/Volumes/" + parts[2]
        // The Mac's own disk shows up in /Volumes as a link to "/": nothing to check there.
        if let type = try? FileManager.default.attributesOfItem(atPath: mountPoint)[.type] as? FileAttributeType,
           type == .typeSymbolicLink {
            return true
        }
        guard let volume = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeURLKey]).volume else {
            return false
        }
        return AppPaths.normalized(volume) == mountPoint
    }

    /// Display names: the folder's own name, with the folder it's in added when two music
    /// folders have the same name ("Music (SSD1)", "Music (SSD2)").
    static func displayNames(for paths: [String]) -> [String] {
        let names = paths.map { path -> String in
            let name = (path as NSString).lastPathComponent
            return name.isEmpty ? path : name
        }
        var result = names
        let groups = Dictionary(grouping: names.indices, by: { names[$0].lowercased() })
        for indices in groups.values where indices.count > 1 {
            for index in indices {
                let parent = ((paths[index] as NSString).deletingLastPathComponent as NSString).lastPathComponent
                if !parent.isEmpty && parent != "/" {
                    result[index] = "\(names[index]) (\(parent))"
                }
            }
        }
        return result
    }
}

import AppKit
import Foundation
import UniformTypeIdentifiers

/// Music opened from outside the library window: Finder's Open With, a double-click when
/// FlacDeck is the default player, and files or folders dropped on a FlacDeck window or on
/// its Dock icon. Only the formats the library takes (LibraryScanner.audioExtensions).
nonisolated enum OpenedFiles {
    /// The audio files in `urls`, in the order given. A folder gives every song under it,
    /// sorted by path the way Finder sorts names ("2" before "10").
    static func audioFiles(in urls: [URL]) -> [LibraryScanner.FileInfo] {
        var files: [LibraryScanner.FileInfo] = []
        var seen = Set<String>()
        for url in urls where url.isFileURL {
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            if values?.isDirectory == true {
                let inside = LibraryScanner.listAudioFiles(in: url).files
                    .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                for file in inside where seen.insert(file.path).inserted {
                    files.append(file)
                }
            } else if LibraryScanner.audioExtensions.contains(url.pathExtension.lowercased()) {
                let path = AppPaths.normalized(url)
                guard seen.insert(path).inserted, FileManager.default.fileExists(atPath: path) else { continue }
                var file = [LibraryScanner.FileInfo(
                    url: url,
                    path: path,
                    size: Int64(values?.fileSize ?? 0),
                    modifiedAt: values?.contentModificationDate?.timeIntervalSince1970 ?? 0
                )]
                CueFiles.match(&file, with: CueFiles.sheets(nextTo: url))
                files += file
            }
        }
        return files
    }

    /// Tags of files that aren't in the library, read a few at a time, in the same order.
    /// A file that can't be read is left out; one with a CUE sheet gives every song in it.
    static func readTracks(_ files: [LibraryScanner.FileInfo], lastID: Int64) async -> [Track] {
        let now = Date().timeIntervalSince1970
        var results = [[Track]](repeating: [], count: files.count)
        await withTaskGroup(of: (Int, [Track]).self) { group in
            var next = 0
            // Eight at a time: enough to be quick, without opening hundreds of files at once.
            while next < min(8, files.count) {
                let index = next
                let file = files[index]
                group.addTask { (index, await LibraryScanner.readTracks(file, known: [:], now: now)) }
                next += 1
            }
            for await (index, tracks) in group {
                results[index] = tracks
                if next < files.count {
                    let index = next
                    let file = files[index]
                    group.addTask { (index, await LibraryScanner.readTracks(file, known: [:], now: now)) }
                    next += 1
                }
            }
        }
        var tracks: [Track] = []
        for (index, track) in results.joined().enumerated() {
            var track = track
            // Below zero: not a row of the library (Track.isInLibrary).
            track.rowID = lastID - 1 - Int64(index)
            tracks.append(track)
        }
        return tracks
    }
}

/// Settings → General → Music files: makes FlacDeck the app Finder opens music with.
/// (FlacDeck never takes this on its own: in Info.plist it's an alternate player.)
enum DefaultPlayer {
    /// The types of LibraryScanner.audioExtensions that macOS knows by name.
    static let types: [UTType] = {
        var types = [
            "org.xiph.flac", "public.mp3", "com.apple.m4a-audio", "public.aac-audio",
            "com.microsoft.waveform-audio", "public.aiff-audio", "public.aifc-audio", "com.apple.coreaudio-format",
        ].compactMap { UTType($0) }
        // These go by FlacDeck's own name or another player's, whichever macOS picked.
        for name in ExtraFormats.extensions.sorted() {
            if let type = UTType(filenameExtension: name, conformingTo: .audio), type.isDeclared, !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }()

    /// How many of the types open with FlacDeck right now.
    static var countOpeningWithFlacDeck: Int {
        types.filter { type in
            guard let app = NSWorkspace.shared.urlForApplication(toOpen: type) else { return false }
            return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
        }.count
    }

    static var isDefault: Bool { countOpeningWithFlacDeck == types.count }

    /// Asks macOS to open every type with this FlacDeck. Returns how many it refused.
    static func makeDefault() async -> Int {
        var refused = 0
        for type in types {
            do {
                try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type)
            } catch {
                refused += 1
                DebugLog.log("Default player: macOS refused \(type.identifier): \(error.localizedDescription)")
            }
        }
        DebugLog.log("Default player: \(types.count - refused) of \(types.count) types open with FlacDeck now")
        return refused
    }
}

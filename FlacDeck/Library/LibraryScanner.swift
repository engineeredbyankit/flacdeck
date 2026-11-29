import Foundation

nonisolated struct ScanSummary: Sendable {
    var filesFound = 0
    var added = 0
    var updated = 0
    var removed = 0
    var unreadable = 0
    var seconds: Double = 0
    /// How the music folder was when the scan ended. When it isn't connected (a drive
    /// unplugged during the scan), nothing was removed.
    var folderState: MusicFolder.State = .connected
    /// False when some folders or files inside couldn't be read: then songs that weren't
    /// found were kept, not removed.
    var complete = true

    var changed: Bool { added + updated + removed > 0 }

    var text: String {
        var line = "\(filesFound) songs (\(added) new, \(updated) changed, \(removed) removed, \(unreadable) unreadable) in \(String(format: "%.1f", seconds)) s"
        if folderState != .connected {
            line += ", folder \(folderState)"
        } else if !complete {
            line += ", some folders couldn't be read so nothing was removed"
        }
        return line
    }

    /// "2 new, 1 removed" or "no changes", for Settings.
    var changeText: String {
        var parts: [String] = []
        if added > 0 { parts.append("\(added) new") }
        if updated > 0 { parts.append("\(updated) changed") }
        if removed > 0 { parts.append("\(removed) removed") }
        return parts.isEmpty ? "no changes" : parts.joined(separator: ", ")
    }
}

/// Brings the database in line with one music folder: new files get their tags read,
/// changed files are read again, missing files are removed. Unchanged files only cost a stat.
/// Songs are only removed when the whole folder was read and it's still there at the end, so
/// a drive that's unplugged, or a folder macOS won't open, never empties the library.
nonisolated enum LibraryScanner {
    static let audioExtensions: Set<String> = ["flac", "mp3", "m4a", "aac", "alac", "wav", "aif", "aiff", "aifc", "caf"]

    struct FileInfo: Sendable {
        let url: URL
        let path: String
        let size: Int64
        let modifiedAt: Double
    }

    static func scan(folder: String, database: LibraryDatabase,
                     progress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws -> ScanSummary {
        let started = Date()
        var summary = ScanSummary()
        let before = MusicFolder.check(folder)
        guard before == .connected else {
            summary.folderState = before
            return summary
        }
        let listing = listAudioFiles(in: URL(fileURLWithPath: folder, isDirectory: true))
        let files = listing.files
        summary.filesFound = files.count

        let known = try database.fileStamps(under: folder)
        var jobs: [(file: FileInfo, stamp: LibraryDatabase.FileStamp?)] = []
        for file in files {
            if let stamp = known[file.path] {
                if stamp.size != file.size || abs(stamp.modifiedAt - file.modifiedAt) > 0.5 {
                    jobs.append((file, stamp))
                }
            } else {
                jobs.append((file, nil))
            }
        }

        let now = Date().timeIntervalSince1970
        var batch: [Track] = []
        var done = 0
        try await withThrowingTaskGroup(of: (Track?, Bool).self) { group in
            var iterator = jobs.makeIterator()
            for _ in 0..<4 {
                guard let job = iterator.next() else { break }
                group.addTask {
                    let track = await readTrack(job.file, existing: job.stamp, now: now)
                    return (track, job.stamp == nil)
                }
            }
            while let result = try await group.next() {
                let (track, isNew) = result
                done += 1
                if let track {
                    batch.append(track)
                    if isNew { summary.added += 1 } else { summary.updated += 1 }
                } else {
                    summary.unreadable += 1
                }
                if batch.count >= 100 {
                    try database.save(batch)
                    batch.removeAll(keepingCapacity: true)
                }
                if done % 25 == 0 || done == jobs.count {
                    progress(done, jobs.count)
                }
                if let job = iterator.next() {
                    group.addTask {
                        let track = await readTrack(job.file, existing: job.stamp, now: now)
                        return (track, job.stamp == nil)
                    }
                }
            }
        }
        try database.save(batch)

        summary.complete = listing.failures == 0
        summary.folderState = MusicFolder.check(folder)
        if summary.folderState == .connected && summary.complete {
            let onDisk = Set(files.map(\.path))
            let removedIDs = known.filter { !onDisk.contains($0.key) }.map { $0.value.id }
            try database.deleteTracks(ids: removedIDs)
            summary.removed = removedIDs.count
        }
        summary.seconds = Date().timeIntervalSince(started)
        return summary
    }

    /// Every audio file under `root`, and how many folders or files couldn't be read.
    static func listAudioFiles(in root: URL) -> (files: [FileInfo], failures: Int) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        var failures = 0
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { url, error in
                failures += 1
                if failures <= 5 {
                    DebugLog.log("Couldn't read \(url.path(percentEncoded: false)): \(error.localizedDescription)")
                }
                return true
            }
        ) else { return ([], 1) }
        var files: [FileInfo] = []
        while let url = enumerator.nextObject() as? URL {
            guard audioExtensions.contains(url.pathExtension.lowercased()) else { continue }
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else {
                failures += 1
                continue
            }
            guard values.isRegularFile == true else { continue }
            files.append(FileInfo(
                url: url,
                path: AppPaths.normalized(url),
                size: Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate?.timeIntervalSince1970 ?? 0
            ))
        }
        return (files, failures)
    }

    static func readTrack(_ file: FileInfo, existing: LibraryDatabase.FileStamp?, now: Double) async -> Track? {
        var tags: TrackTags?
        if file.url.pathExtension.lowercased() == "flac" {
            tags = try? FLACMetadata.read(from: file.url, includePictures: false).tags(fileSize: file.size)
            if let found = tags, found.duration <= 0 {
                // No sample count in the header: ask Apple's decoder for the length.
                tags?.duration = await AVTagReader.read(url: file.url, fileSize: file.size)?.duration ?? 0
            }
        }
        if tags == nil {
            tags = await AVTagReader.read(url: file.url, fileSize: file.size)
        }
        guard let tags else { return nil }

        let fileName = file.url.lastPathComponent
        let title = tags.title.isEmpty ? file.url.deletingPathExtension().lastPathComponent : tags.title
        return Track(
            rowID: existing?.id,
            path: file.path,
            folder: (file.path as NSString).deletingLastPathComponent,
            fileName: fileName,
            fileSize: file.size,
            modifiedAt: file.modifiedAt,
            title: title,
            artist: tags.artist,
            album: tags.album,
            albumArtist: tags.albumArtist,
            genre: tags.genre,
            year: tags.year,
            trackNumber: tags.trackNumber,
            trackTotal: tags.trackTotal,
            discNumber: tags.discNumber,
            discTotal: tags.discTotal,
            duration: tags.duration,
            sampleRate: tags.sampleRate,
            bitDepth: tags.bitDepth,
            channels: tags.channels,
            codec: tags.codec,
            bitrate: tags.bitrate,
            hasEmbeddedLyrics: tags.hasLyrics,
            hasArtwork: tags.hasArtwork,
            addedAt: existing?.addedAt ?? now
        )
    }
}

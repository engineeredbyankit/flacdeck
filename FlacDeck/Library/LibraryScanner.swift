import Foundation

nonisolated struct ScanSummary: Sendable {
    var filesFound = 0
    var added = 0
    var updated = 0
    var removed = 0
    var unreadable = 0
    var seconds: Double = 0

    var changed: Bool { added + updated + removed > 0 }

    var text: String {
        "\(filesFound) songs (\(added) new, \(updated) changed, \(removed) removed, \(unreadable) unreadable) in \(String(format: "%.1f", seconds)) s"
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

/// Brings the database in line with the music folder: new files get their tags read,
/// changed files are read again, missing files are removed. Unchanged files only cost a stat.
nonisolated enum LibraryScanner {
    static let audioExtensions: Set<String> = ["flac", "mp3", "m4a", "aac", "alac", "wav", "aif", "aiff", "aifc", "caf"]

    struct FileInfo: Sendable {
        let url: URL
        let path: String
        let size: Int64
        let modifiedAt: Double
    }

    static func scan(root: URL, database: LibraryDatabase,
                     progress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws -> ScanSummary {
        let started = Date()
        var summary = ScanSummary()
        let files = listAudioFiles(in: root)
        summary.filesFound = files.count

        let known = try database.fileStamps()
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
        let onDisk = Set(files.map(\.path))
        let removedIDs = known.filter { !onDisk.contains($0.key) }.map { $0.value.id }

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
        try database.deleteTracks(ids: removedIDs)
        summary.removed = removedIDs.count
        summary.seconds = Date().timeIntervalSince(started)
        return summary
    }

    static func listAudioFiles(in root: URL) -> [FileInfo] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var files: [FileInfo] = []
        while let url = enumerator.nextObject() as? URL {
            guard audioExtensions.contains(url.pathExtension.lowercased()),
                  let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            files.append(FileInfo(
                url: url,
                path: AppPaths.normalized(url),
                size: Int64(values.fileSize ?? 0),
                modifiedAt: values.contentModificationDate?.timeIntervalSince1970 ?? 0
            ))
        }
        return files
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

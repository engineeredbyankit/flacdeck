import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Cover images for lists and the player, cut down from the song's embedded picture
/// (or a cover.jpg / folder.jpg next to it) and cached on disk as small JPEGs.
nonisolated final class ArtworkStore: @unchecked Sendable {
    static let shared = ArtworkStore()

    private let memory = NSCache<NSString, NSImage>()
    /// Covers already decoded into bitmaps, so drawing them never decodes on the main thread.
    private let decoded = NSCache<NSString, CGImage>()
    /// Big Now Playing covers, about 8 MB each once decoded. Kept apart and few, so a long
    /// listening session doesn't pile them up in memory.
    private let large = NSCache<NSString, CGImage>()
    private let lock = NSLock()
    private var missing = Set<String>()
    private var folderCovers: [String: URL?] = [:]
    private static let coverNames: Set<String> = ["cover", "folder", "front", "album", "albumart", "artwork"]
    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "heic"]

    init() {
        memory.countLimit = 800
        decoded.countLimit = 1_500
        decoded.totalCostLimit = 192 * 1024 * 1024
        large.countLimit = 4
    }

    private static func key(for track: Track, pixelSize: Int) -> String {
        "\(track.path)|\(Int(track.modifiedAt))|\(pixelSize)"
    }

    /// A decoded cover from memory, or nil. Cheap enough to call while drawing a list row.
    func cachedCGImage(for track: Track, pixelSize: Int) -> CGImage? {
        decoded.object(forKey: Self.key(for: track, pixelSize: pixelSize) as NSString)
    }

    /// A small cover for lists, decoded off the main thread and kept in memory.
    func cgImage(for track: Track, pixelSize: Int) async -> CGImage? {
        let key = Self.key(for: track, pixelSize: pixelSize)
        if let cached = decoded.object(forKey: key as NSString) {
            return cached
        }
        if lock.withLock({ missing.contains(key) }) {
            return nil
        }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let data = await self.thumbnailData(for: track, pixelSize: pixelSize, key: key) else { return nil }
            return Self.decode(data)
        }.value
        guard let image else {
            lock.withLock { _ = missing.insert(key) }
            return nil
        }
        decoded.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
        return image
    }

    /// A big cover for Now Playing, made straight from the original picture (not from the
    /// small cached copies), so it stays sharp. Pictures smaller than `maxPixel` keep their size.
    func largeImage(for track: Track, maxPixel: Int) async -> CGImage? {
        let key = "large|" + Self.key(for: track, pixelSize: maxPixel)
        if let cached = large.object(forKey: key as NSString) {
            return cached
        }
        if lock.withLock({ missing.contains(key) }) {
            return nil
        }
        let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let data = await self.sourceData(for: track),
                  let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                kCGImageSourceShouldCacheImmediately: true,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }.value
        guard let image else {
            lock.withLock { _ = missing.insert(key) }
            return nil
        }
        large.setObject(image, forKey: key as NSString)
        return image
    }

    /// Decodes right away, on the calling (background) thread.
    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    func image(for track: Track, pixelSize: Int) async -> NSImage? {
        let key = "\(track.path)|\(Int(track.modifiedAt))|\(pixelSize)"
        if let cached = memory.object(forKey: key as NSString) {
            return cached
        }
        if lock.withLock({ missing.contains(key) }) {
            return nil
        }
        let data = await Task.detached(priority: .userInitiated) {
            await self.thumbnailData(for: track, pixelSize: pixelSize, key: key)
        }.value
        guard let data, let image = NSImage(data: data) else {
            lock.withLock { _ = missing.insert(key) }
            return nil
        }
        memory.setObject(image, forKey: key as NSString)
        return image
    }

    /// Forgets which songs had no cover and which folders had no cover file, so a cover
    /// added later shows up. Called after every library scan.
    func forgetMisses() {
        lock.withLock {
            missing.removeAll()
            folderCovers.removeAll()
        }
    }

    /// Full-size cover bytes, for Control Center.
    func originalData(for track: Track) async -> Data? {
        await Task.detached(priority: .utility) {
            await self.sourceData(for: track)
        }.value
    }

    private func thumbnailData(for track: Track, pixelSize: Int, key: String) async -> Data? {
        let diskURL = AppPaths.artworkFolder.appending(path: Self.fileName(for: key))
        if let cached = try? Data(contentsOf: diskURL) {
            return cached
        }
        guard let source = await sourceData(for: track),
              let thumbnail = Self.makeThumbnail(from: source, maxPixel: pixelSize) else { return nil }
        try? thumbnail.write(to: diskURL, options: .atomic)
        return thumbnail
    }

    private func sourceData(for track: Track) async -> Data? {
        if track.hasArtwork {
            if track.codec == "FLAC" {
                if let picture = (try? FLACMetadata.read(from: track.url, includePictures: true))?.frontCover {
                    return picture.data
                }
            } else if ExtraFormats.contains(track.url), let picture = ExtraTags.read(from: track.url, includePictures: true)?.frontCover {
                return picture.data
            } else if let data = await AVTagReader.artwork(url: track.url) {
                return data
            }
        }
        if let cover = folderCover(in: track.folder) {
            return try? Data(contentsOf: cover)
        }
        return nil
    }

    private func folderCover(in folder: String) -> URL? {
        if let cached = lock.withLock({ folderCovers[folder] }) {
            return cached
        }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        let match = names.first { name in
            let lower = name.lowercased() as NSString
            return Self.coverNames.contains(lower.deletingPathExtension) && Self.imageExtensions.contains(lower.pathExtension)
        }
        let url = match.map { URL(fileURLWithPath: folder).appending(path: $0) }
        lock.withLock { folderCovers[folder] = .some(url) }
        return url
    }

    private static func makeThumbnail(from data: Data, maxPixel: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// FNV-1a hash of the cache key, as a file name.
    private static func fileName(for key: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return String(hash, radix: 16) + ".jpg"
    }
}

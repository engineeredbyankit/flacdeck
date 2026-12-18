import Foundation

/// Reads the packets of the first stream in an Ogg file: the tags of Opus and Vorbis files,
/// and the sound of Opus ones. (Vorbis has its own reader, in libvorbisfile.)
nonisolated final class OggPackets {
    enum Kind {
        case opus, vorbis, other
    }

    struct Page {
        let offset: UInt64
        /// The position in the sound at the end of the last packet that ends here, -1 if none does.
        let granule: Int64
        let isContinued: Bool
        let serial: UInt32
        let segments: [UInt8]
        let body: [UInt8]
        var end: UInt64 { offset + 27 + UInt64(segments.count) + UInt64(body.count) }
    }

    private let handle: FileHandle
    let length: UInt64
    private(set) var serial: UInt32 = 0
    private var next: UInt64 = 0
    /// Packets of the current page that weren't handed out yet.
    private var ready: [[UInt8]] = []
    private var partial: [UInt8]?
    /// Read ahead, so each small page isn't a read of its own.
    private var window: [UInt8] = []
    private var windowStart: UInt64 = 0

    init(url: URL) throws {
        handle = try FileHandle(forReadingFrom: url)
        length = try handle.seekToEnd()
        guard let first = try page(at: 0) else { throw ExtraFormats.Failure.unreadable("This isn't an Ogg file, or it's damaged.") }
        serial = first.serial
    }

    deinit { try? handle.close() }

    static func kind(of url: URL) throws -> Kind {
        guard let packet = try OggPackets(url: url).packet() else { return .other }
        if packet.starts(with: Array("OpusHead".utf8)) { return .opus }
        if packet.starts(with: [1] + Array("vorbis".utf8)) { return .vorbis }
        return .other
    }

    private func bytes(at offset: UInt64, count: Int) throws -> ArraySlice<UInt8>? {
        guard offset + UInt64(count) <= length else { return nil }
        if offset < windowStart || offset + UInt64(count) > windowStart + UInt64(window.count) {
            try handle.seek(toOffset: offset)
            window = [UInt8](try handle.read(upToCount: max(count, 131_072)) ?? Data())
            windowStart = offset
            guard window.count >= count else { return nil }
        }
        let start = Int(offset - windowStart)
        return window[start..<(start + count)]
    }

    /// The page that starts exactly at `offset`.
    func page(at offset: UInt64) throws -> Page? {
        guard let head = try bytes(at: offset, count: 27).map(Array.init), head.starts(with: Array("OggS".utf8)), head[4] == 0,
              let table = try bytes(at: offset + 27, count: Int(head[26])).map(Array.init),
              let body = try bytes(at: offset + 27 + UInt64(table.count), count: table.reduce(0) { $0 + Int($1) }) else { return nil }
        let granule = (0..<8).reduce(UInt64(0)) { $0 | UInt64(head[6 + $1]) << (8 * UInt64($1)) }
        let serial = (0..<4).reduce(UInt32(0)) { $0 | UInt32(head[14 + $1]) << (8 * UInt32($1)) }
        return Page(offset: offset, granule: Int64(bitPattern: granule), isContinued: head[5] & 1 != 0, serial: serial, segments: table, body: Array(body))
    }

    /// The first page of this stream at or after `offset` and before `limit`.
    func page(from offset: UInt64, before limit: UInt64) throws -> Page? {
        var at = offset
        while at + 27 <= limit {
            guard let found = try bytes(at: at, count: Int(min(UInt64(65_536), length - at))) else { return nil }
            var index = found.startIndex
            var next: UInt64?
            while index + 4 <= found.endIndex {
                if found[index] == 0x4F, found[index + 1] == 0x67, found[index + 2] == 0x67, found[index + 3] == 0x53 {
                    next = at + UInt64(index - found.startIndex)
                    break
                }
                index += 1
            }
            guard let candidate = next else {
                at += UInt64(max(found.count - 3, 1))
                continue
            }
            guard candidate < limit else { return nil }
            if let page = try page(at: candidate) {
                if page.serial == serial { return page }
                at = page.end
            } else {
                at = candidate + 1
            }
        }
        return nil
    }

    /// The next packet, nil at the end of the stream.
    func packet() throws -> [UInt8]? {
        while ready.isEmpty {
            guard let page = try page(from: next, before: length) else { return nil }
            take(page, dropContinued: false)
        }
        return ready.removeFirst()
    }

    private func take(_ page: Page, dropContinued: Bool) {
        next = page.end
        var packet = page.isContinued ? (partial ?? []) : []
        // The rest of a packet whose start was never read.
        var skipping = page.isContinued && (partial == nil || dropContinued)
        partial = nil
        var index = 0
        var open = false
        for size in page.segments {
            packet += page.body[index..<(index + Int(size))]
            index += Int(size)
            open = size == 255
            if !open {
                if !skipping { ready.append(packet) }
                skipping = false
                packet = []
            }
        }
        if open, !skipping { partial = packet }
    }

    /// Where the next packet's page starts, when nothing of the last page is left.
    var isBetweenPages: Bool { ready.isEmpty && partial == nil }
    var offset: UInt64 { next }

    /// Goes on from the packets after `page`: the ones that end on it are done.
    func resume(after page: Page) {
        ready = []
        partial = nil
        take(page, dropContinued: true)
        ready = []
    }

    func restart(at offset: UInt64) {
        ready = []
        partial = nil
        next = offset
    }

    /// The position at the end of the stream, from its last page.
    func lastGranule() throws -> Int64? {
        var reach: UInt64 = 131_072
        while true {
            let start = length > reach ? length - reach : 0
            var at = start
            var last: Int64?
            while let page = try page(from: at, before: length) {
                if page.granule >= 0 { last = page.granule }
                at = page.end
            }
            if last != nil || start == 0 { return last }
            reach *= 8
        }
    }
}

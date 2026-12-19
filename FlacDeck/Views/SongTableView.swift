import AppKit
import QuartzCore
import SwiftUI

/// A long song list as an AppKit table. Rows are plain AppKit views and covers are decoded
/// ahead of time, so scrolling keeps up with a 120 Hz display.
struct SongTableView: NSViewRepresentable {
    let tracks: [Track]
    /// Changes whenever `tracks` changes; the table only reloads then.
    let version: Int
    let currentPath: String?
    let isPlaying: Bool
    let look: SongTableLook
    let revealRequest: Int
    /// Show the playing song as soon as the table opens (Show Playing Song switched to it).
    let revealOnOpen: Bool
    /// Leaves out the Folder column where the table is too narrow for every column (Studio).
    var dropsFolderWhenNarrow = false
    let onPlay: ([Track], Int) -> Void
    let makeMenu: ([Track]) -> [NSMenuItem]

    func makeCoordinator() -> SongTableCoordinator {
        SongTableCoordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator
        let table = SongNSTableView()
        table.songCoordinator = coordinator
        table.style = .inset
        table.rowHeight = 44
        table.intercellSpacing = NSSize(width: 12, height: 0)
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = false
        // The columns are fitted to the table's width in SongTableCoordinator.fitColumns.
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.gridStyleMask = []

        let columns: [(id: String, title: String, width: CGFloat, min: CGFloat, key: String?)] = [
            ("cover", "", 32, 32, nil),
            ("title", "Title", 300, 160, "title"),
            ("artist", "Artist", 200, 90, "artist"),
            ("folder", "Folder", 180, 90, "folder"),
            ("format", "Quality", 92, 84, "format"),
            ("time", "Time", 48, 44, "duration"),
        ]
        for spec in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
            column.headerCell = SongHeaderCell(textCell: spec.title)
            column.title = spec.title
            column.width = spec.width
            column.minWidth = spec.min
            if spec.id == "cover" || spec.id == "format" {
                column.maxWidth = spec.width
                column.resizingMask = []
            }
            if spec.id == "time" {
                column.headerCell.alignment = .right
            }
            if let key = spec.key {
                column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true)
            }
            table.addTableColumn(column)
        }
        table.headerView = SongHeaderView(frame: NSRect(x: 0, y: 0, width: 100, height: 28))
        table.sortDescriptors = [NSSortDescriptor(key: "title", ascending: true)]
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(SongTableCoordinator.doubleClicked(_:))
        let menu = NSMenu()
        menu.delegate = coordinator
        table.menu = menu

        let scroll = SongTableScrollView()
        scroll.onWidthChange = { [weak coordinator] in coordinator?.fitColumns() }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = true
        coordinator.table = table
        coordinator.styleHeaders()
        // An older request was already handled by the table it was made for.
        coordinator.revealRequest = revealOnOpen ? -1 : revealRequest
        return scroll
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onPlay = onPlay
        coordinator.makeMenu = makeMenu
        coordinator.setLook(look)
        if coordinator.dropsFolderWhenNarrow != dropsFolderWhenNarrow {
            coordinator.dropsFolderWhenNarrow = dropsFolderWhenNarrow
            coordinator.fitColumns()
        }
        if coordinator.version != version {
            coordinator.version = version
            coordinator.setTracks(tracks)
        }
        coordinator.setPlaying(path: currentPath, playing: isPlaying)
        if coordinator.revealRequest != revealRequest {
            coordinator.revealRequest = revealRequest
            coordinator.revealCurrent()
        }
    }
}

/// Says when the table gets another width, so its columns can be fitted to it.
final class SongTableScrollView: NSScrollView {
    var onWidthChange: (() -> Void)?
    private var lastWidth: CGFloat = 0

    override func tile() {
        super.tile()
        guard abs(contentSize.width - lastWidth) > 0.5 else { return }
        lastWidth = contentSize.width
        onWidthChange?()
    }
}

final class SongNSTableView: NSTableView {
    weak var songCoordinator: SongTableCoordinator?

    override func keyDown(with event: NSEvent) {
        // Return plays the selected song.
        if event.keyCode == 36 || event.keyCode == 76 {
            songCoordinator?.playSelection()
            return
        }
        super.keyDown(with: event)
    }
}

final class SongTableCoordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    weak var table: NSTableView?
    private(set) var rows: [Track] = []
    var version = -1
    var revealRequest = 0
    var dropsFolderWhenNarrow = false
    var onPlay: ([Track], Int) -> Void = { _, _ in }
    var makeMenu: ([Track]) -> [NSMenuItem] = { _ in [] }
    private var currentPath: String?
    private var isPlaying = false
    private(set) var look = SongTableLook(dark: true, glass: false)
    private var scrollObserver: NSObjectProtocol?

    override init() {
        super.init()
        #if DEBUG
        scrollObserver = NotificationCenter.default.addObserver(forName: .flacDeckScrollTest, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.runScrollTest()
            }
        }
        #endif
    }

    // MARK: Data

    func setTracks(_ tracks: [Track]) {
        let selected = Set(selectedTracks().map(\.path))
        rows = sorted(tracks)
        table?.reloadData()
        if !selected.isEmpty {
            let indexes = IndexSet(rows.indices.filter { selected.contains(rows[$0].path) })
            table?.selectRowIndexes(indexes, byExtendingSelection: false)
        }
    }

    private func sorted(_ tracks: [Track]) -> [Track] {
        guard let descriptor = table?.sortDescriptors.first, let key = descriptor.key else { return tracks }
        let ascending = descriptor.ascending
        func text(_ track: Track) -> String {
            switch key {
            case "artist": track.displayArtist
            case "album": track.displayAlbum
            case "folder": (track.folder as NSString).lastPathComponent
            case "format": track.formatSummary
            default: track.title
            }
        }
        let result: [Track]
        if key == "duration" {
            result = tracks.sorted { $0.duration < $1.duration }
        } else {
            result = tracks.sorted {
                let order = text($0).localizedStandardCompare(text($1))
                if order == .orderedSame {
                    return $0.title.localizedStandardCompare($1.title) == .orderedAscending
                }
                return order == .orderedAscending
            }
        }
        return ascending ? result : result.reversed()
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        setTracks(rows)
        tableView.headerView?.needsDisplay = true
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn, rows.indices.contains(row) else { return nil }
        let track = rows[row]
        let identifier = column.identifier
        let isCurrent = track.path == currentPath
        switch identifier.rawValue {
        case "cover":
            let cell = (tableView.makeView(withIdentifier: identifier, owner: nil) as? CoverCell) ?? CoverCell(identifier: identifier)
            cell.show(track, isCurrent: isCurrent, isPlaying: isPlaying)
            return cell
        case "format":
            let cell = (tableView.makeView(withIdentifier: identifier, owner: nil) as? ChipCell) ?? ChipCell(identifier: identifier)
            cell.show(track.formatSummary, isHiRes: track.isHiRes, look: look)
            return cell
        default:
            let cell = (tableView.makeView(withIdentifier: identifier, owner: nil) as? TextCell) ?? TextCell(identifier: identifier)
            switch identifier.rawValue {
            case "title":
                cell.show(track.title, color: look.text, weight: isCurrent ? .semibold : .regular)
            case "artist":
                cell.show(track.displayArtist, color: look.secondaryText)
            case "folder":
                cell.show((track.folder as NSString).lastPathComponent, color: look.secondaryText)
            case "time":
                cell.show(Format.time(track.duration), color: look.secondaryText, trailing: true, digits: true)
            default:
                cell.show(track.displayAlbum, color: look.secondaryText)
            }
            return cell
        }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = (tableView.makeView(withIdentifier: SongRowView.identifier, owner: nil) as? SongRowView) ?? SongRowView()
        view.identifier = SongRowView.identifier
        view.look = look
        return view
    }

    // MARK: Columns

    /// Shares the table's width between Title, Artist and Folder, in the proportions they have
    /// (also after one was dragged), so the last column, Time, is always whole. Below their
    /// smallest widths the table scrolls sideways.
    func fitColumns() {
        guard let table, let scroll = table.enclosingScrollView else { return }
        if let folder = table.tableColumns.first(where: { $0.identifier.rawValue == "folder" }) {
            let hides = dropsFolderWhenNarrow && scroll.contentSize.width < 640
            if folder.isHidden && !hides {
                // Back with the widths they start with: the others were fitted without it.
                for (id, width) in [("title", 300.0), ("artist", 200.0), ("folder", 180.0)] {
                    table.tableColumns.first { $0.identifier.rawValue == id }?.width = width
                }
            }
            folder.isHidden = hides
        }
        let columns = table.tableColumns.filter { !$0.isHidden }
        let flexible = columns.filter { $0.resizingMask.contains(.autoresizingMask) && $0.identifier.rawValue != "time" }
        let taken = flexible.reduce(0) { $0 + $1.width }
        guard taken > 0, let last = table.tableColumns.indices.last else { return }
        // What the table itself adds around the columns (its inset and the spacing).
        let extra = table.rect(ofColumn: last).maxX - columns.reduce(0) { $0 + $1.width }
        let margin = table.rect(ofColumn: 0).minX
        let fixed = columns.reduce(0) { $0 + $1.width } - taken
        var space = scroll.contentSize.width - fixed - extra - margin
        var rest = flexible
        // Columns at their smallest width stay there, the others share what's left.
        while let small = rest.first(where: { $0.width / rest.reduce(0) { $0 + $1.width } * space < $0.minWidth }) {
            small.width = small.minWidth
            space -= small.minWidth
            rest.removeAll { $0 === small }
            if rest.isEmpty { break }
        }
        let shared = rest.reduce(0) { $0 + $1.width }
        for column in rest where shared > 0 {
            column.width = (column.width / shared * space).rounded(.down)
        }
    }

    // MARK: Playing song

    func setLook(_ newLook: SongTableLook) {
        guard newLook != look else { return }
        look = newLook
        styleHeaders()
        table?.reloadData()
    }

    /// The column titles in this look's colors.
    func styleHeaders() {
        (table?.headerView as? SongHeaderView)?.look = look
    }

    func setPlaying(path: String?, playing: Bool) {
        guard path != currentPath || playing != isPlaying else { return }
        let previous = currentPath
        currentPath = path
        isPlaying = playing
        reloadRows(for: previous)
        if path != previous {
            reloadRows(for: path)
        }
    }

    private func reloadRows(for path: String?) {
        guard let path, let table, let row = rows.firstIndex(where: { $0.path == path }) else { return }
        table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet([0, 1]))
    }

    func revealCurrent() {
        guard let table, let path = currentPath, let row = rows.firstIndex(where: { $0.path == path }) else { return }
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    // MARK: Actions

    @objc func doubleClicked(_ sender: NSTableView) {
        let row = sender.clickedRow
        guard rows.indices.contains(row) else { return }
        onPlay(rows, row)
    }

    /// Return: plays from the selected song on, or just the selected songs when there are several.
    func playSelection() {
        guard let table else { return }
        let selected = selectedTracks()
        if selected.count > 1 {
            onPlay(selected, 0)
            return
        }
        guard let row = table.selectedRowIndexes.first, rows.indices.contains(row) else { return }
        onPlay(rows, row)
    }

    private func selectedTracks() -> [Track] {
        guard let table else { return [] }
        return table.selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let table else { return }
        var indexes = table.selectedRowIndexes
        if table.clickedRow >= 0, !indexes.contains(table.clickedRow) {
            indexes = IndexSet(integer: table.clickedRow)
        }
        let chosen = indexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
        guard let first = indexes.first, !chosen.isEmpty else { return }
        let allRows = rows
        // Several songs selected: Play plays just those. One song: the list from there on.
        menu.addItem(ClosureMenuItem(title: chosen.count > 1 ? "Play \(chosen.count) Songs" : "Play") { [weak self] in
            if chosen.count > 1 {
                self?.onPlay(chosen, 0)
            } else {
                self?.onPlay(allRows, first)
            }
        })
        menu.addItem(.separator())
        for item in makeMenu(chosen) {
            menu.addItem(item)
        }
    }

    // MARK: Scroll test (debug builds)

    #if DEBUG
    private var displayLink: CADisplayLink?
    private var testStart: CFTimeInterval = 0
    private var lastFrame: CFTimeInterval = 0
    private var frames = 0
    private var slowFrames = 0
    private var longestFrame: CFTimeInterval = 0

    /// Scrolls through every song at a steady speed and logs how many frames were drawn.
    func runScrollTest() {
        guard displayLink == nil, let table, let scroll = table.enclosingScrollView, rows.count > 20 else {
            DebugLog.log("scrolltest: open All Songs first")
            return
        }
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        frames = 0
        slowFrames = 0
        longestFrame = 0
        testStart = 0
        lastFrame = 0
        let link = scroll.displayLink(target: self, selector: #selector(scrollStep(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        let rate = table.window?.screen?.maximumFramesPerSecond ?? 0
        DebugLog.log("scrolltest: \(rows.count) songs, screen up to \(rate) Hz")
    }

    @objc private func scrollStep(_ link: CADisplayLink) {
        guard let table, let scroll = table.enclosingScrollView else {
            link.invalidate()
            displayLink = nil
            return
        }
        let now = link.timestamp
        if testStart == 0 {
            testStart = now
            lastFrame = now
            return
        }
        let gap = now - lastFrame
        lastFrame = now
        frames += 1
        longestFrame = max(longestFrame, gap)
        if gap > 1.5 / 120 {
            slowFrames += 1
        }
        // 2,400 points a second: a fast flick through the list.
        let maxY = max(table.frame.height - scroll.contentView.bounds.height, 0)
        let y = min((now - testStart) * 2_400, maxY)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
        // A big library would take minutes to get to the end: 10 seconds is enough to measure.
        if y >= maxY || now - testStart >= 10 {
            link.invalidate()
            displayLink = nil
            let seconds = now - testStart
            let fps = Double(frames) / max(seconds, 0.001)
            DebugLog.log(String(format: "scrolltest: %.2f s, %d frames, %.1f fps, %d frames over 12.5 ms, longest %.1f ms",
                                seconds, frames, fps, slowFrames, longestFrame * 1000))
        }
    }
    #endif
}

extension Notification.Name {
    static let flacDeckScrollTest = Notification.Name("FlacDeckScrollTest")
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("not used")
    }

    @objc private func fire() {
        handler()
    }
}

// MARK: Cells

/// The table's colors for one look (see Palette).
struct SongTableLook: Equatable {
    let dark: Bool
    let glass: Bool

    private var palette: Palette { Palette(dark: dark, glass: glass) }
    var text: NSColor { NSColor(palette.text) }
    var secondaryText: NSColor { NSColor(palette.secondaryText) }
    var chipBorder: NSColor { NSColor(palette.chipBorder) }
    var line: NSColor { NSColor(palette.line) }
    var selectedRow: NSColor { NSColor(palette.selectedRow) }
}

/// The selected songs' highlight, the same as in every other list (RowHighlight). Text keeps its
/// colors when selected.
final class SongRowView: NSTableRowView {
    static let identifier = NSUserInterfaceItemIdentifier("songRow")
    var look = SongTableLook(dark: true, glass: false) {
        didSet { if look != oldValue { needsDisplay = true } }
    }

    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override func drawSelection(in dirtyRect: NSRect) {
        let songs = (superview as? NSTableView)?.songsSpan ?? bounds.insetBy(dx: 16, dy: 0).horizontal
        let box = NSRect(x: songs.lowerBound - RowShape.side, y: bounds.minY, width: songs.upperBound - songs.lowerBound + RowShape.side * 2, height: bounds.height)
        look.selectedRow.setFill()
        NSBezierPath(roundedRect: box.insetBy(dx: 0, dy: RowShape.gap), xRadius: RowShape.radius, yRadius: RowShape.radius).fill()
    }
}

private extension NSRect {
    var horizontal: ClosedRange<CGFloat> { minX...maxX }
}

private extension NSTableView {
    /// Where a column's cells start and end: without the space between columns, which the header's
    /// own boxes include.
    func cellSpan(ofColumn index: Int) -> ClosedRange<CGFloat> {
        let frame = numberOfRows > 0 ? frameOfCell(atColumn: index, row: 0) : rect(ofColumn: index).insetBy(dx: intercellSpacing.width / 2, dy: 0)
        return frame.minX...max(frame.maxX, frame.minX)
    }

    /// From the covers' left edge to the times' right edge, where the page's title and buttons
    /// start and end too.
    var songsSpan: ClosedRange<CGFloat>? {
        guard let first = tableColumns.firstIndex(where: { !$0.isHidden }), let last = tableColumns.lastIndex(where: { !$0.isHidden }) else { return nil }
        let left = cellSpan(ofColumn: first).lowerBound, right = cellSpan(ofColumn: last).upperBound - TextCell.textInset
        return right > left ? left...right : nil
    }
}

/// Small grey titles over one hairline that's as wide as the songs. macOS draws lines between the
/// titles too, and its own line goes on past the songs.
final class SongHeaderView: NSTableHeaderView {
    var look = SongTableLook(dark: true, glass: false) {
        didSet { if look != oldValue { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let table = tableView else { return }
        for (index, column) in table.tableColumns.enumerated() where !column.isHidden {
            // The table scrolls sideways in a narrow window, and the header with it.
            let cells = table.cellSpan(ofColumn: index)
            column.headerCell.draw(withFrame: NSRect(x: cells.lowerBound, y: bounds.minY, width: cells.upperBound - cells.lowerBound, height: bounds.height), in: self)
        }
        guard let songs = table.songsSpan else { return }
        look.line.setFill()
        NSRect(x: songs.lowerBound, y: isFlipped ? bounds.maxY - 1 : bounds.minY, width: songs.upperBound - songs.lowerBound, height: 1).fill()
    }
}

/// A column's title, with a small arrow after it while the songs are sorted by it.
final class SongHeaderCell: NSTableHeaderCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let header = controlView as? SongHeaderView, let table = header.tableView, !stringValue.isEmpty else { return }
        let sorted = table.sortDescriptors.first
        let key = table.tableColumns.first { $0.headerCell === self }?.sortDescriptorPrototype?.key
        let isSorted = key != nil && sorted?.key == key
        let title = NSAttributedString(string: stringValue, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: isSorted ? header.look.text : header.look.secondaryText,
        ])
        let size = title.size()
        let trailing = alignment == .right
        // Right over the text of its column.
        let inset = key == "format" ? ChipCell.textInset : TextCell.textInset
        let x = trailing ? cellFrame.maxX - inset - size.width : cellFrame.minX + inset
        let y = cellFrame.midY - size.height / 2 - 1
        title.draw(at: NSPoint(x: x, y: y))
        guard isSorted, let arrow = NSImage(systemSymbolName: sorted?.ascending == true ? "chevron.up" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .bold).applying(.init(paletteColors: [header.look.secondaryText]))) else { return }
        let arrowX = trailing ? x - arrow.size.width - 4 : x + size.width + 4
        arrow.draw(in: NSRect(x: arrowX, y: cellFrame.midY - arrow.size.height / 2 - 1, width: arrow.size.width, height: arrow.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
}

final class TextCell: NSTableCellView {
    /// Where the text starts in the cell.
    static let textInset: CGFloat = 2
    private let label = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        label.cell?.truncatesLastVisibleLine = true
        addSubview(label)
        textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    func show(_ text: String, color: NSColor, weight: NSFont.Weight = .regular, trailing: Bool = false, digits: Bool = false) {
        label.stringValue = text
        label.textColor = color
        label.alignment = trailing ? .right : .left
        label.font = digits ? .monospacedDigitSystemFont(ofSize: 12, weight: weight) : .systemFont(ofSize: 13, weight: weight)
    }
}

/// The song's cover, with a speaker on it while it's the playing song.
final class CoverCell: NSTableCellView {
    private let art = NSImageView()
    private let shade = NSView()
    private let icon = NSImageView()
    private var path: String?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        art.translatesAutoresizingMaskIntoConstraints = false
        art.imageScaling = .scaleProportionallyUpOrDown
        art.wantsLayer = true
        art.layer?.cornerRadius = 5
        art.layer?.masksToBounds = true
        shade.translatesAutoresizingMaskIntoConstraints = false
        shade.wantsLayer = true
        shade.layer?.cornerRadius = 5
        shade.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        icon.contentTintColor = .white
        addSubview(art)
        addSubview(shade)
        addSubview(icon)
        NSLayoutConstraint.activate([
            // Its left edge is the page title's.
            art.leadingAnchor.constraint(equalTo: leadingAnchor),
            art.centerYAnchor.constraint(equalTo: centerYAnchor),
            art.widthAnchor.constraint(equalToConstant: 30),
            art.heightAnchor.constraint(equalToConstant: 30),
            shade.leadingAnchor.constraint(equalTo: art.leadingAnchor),
            shade.trailingAnchor.constraint(equalTo: art.trailingAnchor),
            shade.topAnchor.constraint(equalTo: art.topAnchor),
            shade.bottomAnchor.constraint(equalTo: art.bottomAnchor),
            icon.centerXAnchor.constraint(equalTo: art.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: art.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    func show(_ track: Track, isCurrent: Bool, isPlaying: Bool) {
        shade.isHidden = !isCurrent
        icon.isHidden = !isCurrent
        if isCurrent {
            icon.image = NSImage(systemSymbolName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill",
                                 accessibilityDescription: isPlaying ? "Playing" : "Paused")
        }
        guard path != track.path || art.image == nil else { return }
        path = track.path
        let pixels = ArtworkView.pixelSize(for: 30)
        if let cached = ArtworkStore.shared.cachedCGImage(for: track, pixelSize: pixels) {
            art.image = NSImage(cgImage: cached, size: NSSize(width: 30, height: 30))
            art.layer?.backgroundColor = nil
            return
        }
        art.image = nil
        art.layer?.backgroundColor = NSColor.quaternaryLabelColor.cgColor
        let expected = track.path
        Task { [weak self] in
            guard let image = await ArtworkStore.shared.cgImage(for: track, pixelSize: pixels) else { return }
            guard let self, self.path == expected else { return }
            self.art.image = NSImage(cgImage: image, size: NSSize(width: 30, height: 30))
            self.art.layer?.backgroundColor = nil
        }
    }
}

/// "FLAC 24/96" in a thin outline. Only hi-res songs get the outline, so they stand out.
final class ChipCell: NSTableCellView {
    /// Where the text starts in the cell. Formats without an outline keep the outline's space.
    static let textInset: CGFloat = 8
    private let label = NSTextField(labelWithString: "")
    private let box = NSView()

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        box.wantsLayer = true
        box.layer?.cornerRadius = 5
        box.layer?.borderWidth = 1
        box.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 10, weight: .bold)
        label.lineBreakMode = .byClipping
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(box)
        box.addSubview(label)
        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            box.centerYAnchor.constraint(equalTo: centerYAnchor),
            box.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            label.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6),
            label.topAnchor.constraint(equalTo: box.topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -2),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    func show(_ text: String, isHiRes: Bool, look: SongTableLook) {
        label.stringValue = text
        label.font = .systemFont(ofSize: isHiRes ? 10 : 11, weight: isHiRes ? .bold : .regular)
        label.textColor = isHiRes ? look.text : look.secondaryText
        box.layer?.borderWidth = isHiRes ? 1 : 0
        box.layer?.borderColor = look.chipBorder.cgColor
    }
}

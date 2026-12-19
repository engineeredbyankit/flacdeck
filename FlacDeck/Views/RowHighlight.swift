import AppKit
import SwiftUI

// The selected songs in every list have the same soft, rounded highlight, and the text on it keeps
// its colors. macOS would draw a solid bar in the accent color: a dark grey one here, with dark
// text on it in light mode.

extension View {
    /// The highlight behind a row of a List while its song is selected.
    func rowHighlight<ID: Hashable>(_ id: ID, in selection: Binding<Set<ID>>) -> some View {
        modifier(HighlightedRow(id: id, selection: selection))
    }

    /// The same box behind a row that draws its highlight itself, like in Up Next. `color` is clear
    /// while there's nothing to show.
    func rowBox(_ color: Color) -> some View {
        background {
            RoundedRectangle(cornerRadius: RowShape.radius, style: .continuous)
                .fill(color)
                .padding(.horizontal, -RowShape.side)
                .padding(.vertical, RowShape.gap)
        }
    }

    /// For rows that open or play something with one click (artists, folders, the songs on Home):
    /// a light highlight while the pointer is on them.
    func highlightsOnHover() -> some View {
        modifier(HoverHighlight())
    }
}

private struct HoverHighlight: ViewModifier {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .rowBox(hovering ? Palette(scheme, glass: settings.isGlass).hoveredRow : .clear)
            .onHover { hovering = $0 }
    }
}

private struct HighlightedRow<ID: Hashable>: ViewModifier {
    let id: ID
    let selection: Binding<Set<ID>>
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.listRowBackground(RowHighlight(id: id, selection: selection, color: Palette(scheme, glass: settings.isGlass).selectedRow))
    }
}

/// Only this view follows the selection, so selecting a song doesn't make the whole list again.
/// macOS makes it outside the app's environment, so the color comes from the row.
private struct RowHighlight<ID: Hashable>: View {
    let id: ID
    @Binding var selection: Set<ID>
    let color: Color

    var body: some View {
        RoundedRectangle(cornerRadius: RowShape.radius, style: .continuous)
            .fill(selection.contains(id) ? color : .clear)
            .background(SystemSelectionOff())
            .padding(.horizontal, RowShape.side)
            .padding(.vertical, RowShape.gap)
    }
}

/// The highlight's shape in every list: a little wider than the row's cover and text.
enum RowShape {
    static let radius: CGFloat = 9
    /// The free space beside it in the row.
    static let side: CGFloat = 8
    /// Half the space between two highlights, so several selected songs stay apart.
    static let gap: CGFloat = 1
}

/// Turns off the selection that macOS draws in the list it's in. SwiftUI has nothing for that, so
/// this looks for the AppKit table around it.
struct SystemSelectionOff: NSViewRepresentable {
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.apply() }

    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        func apply() {
            guard let table = enclosingScrollView?.documentView as? NSTableView,
                  table.selectionHighlightStyle != .none else { return }
            table.selectionHighlightStyle = .none
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

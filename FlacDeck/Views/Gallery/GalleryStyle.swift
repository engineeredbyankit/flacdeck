import AppKit
import SwiftUI

/// Sizes the Gallery look's window is built from.
nonisolated enum GalleryLayout {
    static let panelWidth: CGFloat = 300
    static let barHeight: CGFloat = 62
    /// The free space left and right inside the player panel.
    static let panelSide: CGFloat = 16
}

/// Play, Shuffle and Resume in the Gallery look: a filled capsule for the main one, a quiet
/// one for the others.
struct GalleryPillStyle: ButtonStyle {
    var primary = false
    /// On a cover: white and see-through white, in light mode too.
    var onCover = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let palette = Palette(scheme)
        let light = onCover || scheme == .dark
        let fill: Color = primary ? (light ? Color(hex: 0xF4F5F7) : Color(hex: 0x15161A))
            : (onCover ? .white.opacity(0.22) : palette.panel)
        let text: Color = primary ? (light ? Color(hex: 0x111214) : .white) : (onCover ? .white : palette.text)
        configuration.label
            .labelStyle(GalleryPillLabel())
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.4)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct GalleryPillLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon
                .font(.system(size: 11, weight: .bold))
            configuration.title
        }
    }
}

/// The round symbol buttons at the top right of the window.
struct GalleryIconStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let palette = Palette(scheme)
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(hovering ? palette.text : palette.icon)
            .frame(width: 28, height: 28)
            .background(Circle().fill(configuration.isPressed ? palette.selection : (hovering ? palette.field : .clear)))
            .contentShape(Circle())
            .onHover { hovering = $0 }
    }
}

/// Lets clicks through the empty title bar to the tabs and buttons behind it: macOS keeps the
/// clicks in a window's top 32 points for moving it, also when the title bar is see-through
/// (WindowDragArea does that here). It sits in the title bar under the traffic lights.
final class TitleBarPassThrough: NSView {
    static func install(in window: NSWindow) {
        guard let close = window.standardWindowButton(.closeButton), let bar = close.superview,
              !bar.subviews.contains(where: { $0 is TitleBarPassThrough }) else { return }
        let view = TitleBarPassThrough(frame: bar.bounds)
        view.autoresizingMask = [.width, .height]
        bar.addSubview(view, positioned: .below, relativeTo: bar.subviews.first)
    }

    static func remove(from window: NSWindow) {
        window.standardWindowButton(.closeButton)?.superview?.subviews
            .filter { $0 is TitleBarPassThrough }
            .forEach { $0.removeFromSuperview() }
    }

    // Else the window server moves the window before the click gets here.
    override var mouseDownCanMoveWindow: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // In full screen macOS puts the title bar in a window of its own, over the content.
        guard let superview, let window, let content = window.contentView, let frame = content.superview,
              !window.styleMask.contains(.fullScreen), super.hitTest(point) != nil else { return nil }
        return content.hitTest(frame.convert(superview.convert(point, to: nil), from: nil))
    }
}

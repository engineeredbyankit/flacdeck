import SwiftUI

// FlacDeck's colors, shared by the app and the desktop widget.
// Dark mode is pure black with silver; light mode is silver, like the icon. Liquid Glass
// (macOS 26 and later) lets the desktop show through, so its text and lines are stronger.

extension Color {
    /// An sRGB color from 0xRRGGBB.
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// The colors for one look: dark or light, solid or Liquid Glass.
struct Palette {
    /// The desktop widget keeps its brighter greys: it sits on the wallpaper, not on the app's
    /// nearly black glass.
    private static let isWidget = Bundle.main.bundleURL.pathExtension == "appex"

    let isDark: Bool
    let isGlass: Bool

    init(_ scheme: ColorScheme, glass: Bool = false) {
        isDark = scheme == .dark
        isGlass = glass
    }

    init(dark: Bool, glass: Bool = false) {
        isDark = dark
        isGlass = glass
    }

    private func pick(dark: Color, darkGlass: Color, light: Color, lightGlass: Color) -> Color {
        switch (isDark, isGlass) {
        case (true, false): dark
        case (true, true): darkGlass
        case (false, false): light
        case (false, true): lightGlass
        }
    }

    /// Titles and body text.
    var text: Color {
        pick(dark: Color(hex: 0xF4F5F7), darkGlass: .white, light: Color(hex: 0x1B1C1F), lightGlass: Color(hex: 0x111214))
    }

    /// Artists, counts, times.
    var secondaryText: Color {
        pick(dark: Color(hex: 0x9EA1A8), darkGlass: Color(hex: Self.isWidget ? 0xE2E3E7 : 0xBCC0C9), light: Color(hex: 0x5D6067), lightGlass: Color(hex: 0x3B3E45))
    }

    /// Hairlines between rows and around cards.
    var line: Color {
        pick(dark: .white.opacity(0.10), darkGlass: .white.opacity(Self.isWidget ? 0.18 : 0.12), light: .black.opacity(0.085), lightGlass: .black.opacity(0.10))
    }

    /// Raised surfaces: the sidebar, buttons, cards.
    var card: Color {
        pick(dark: .white.opacity(0.055), darkGlass: .white.opacity(0.10), light: .black.opacity(0.04), lightGlass: .white.opacity(0.30))
    }

    /// The search field.
    var field: Color {
        pick(dark: .white.opacity(0.08), darkGlass: .white.opacity(0.14), light: .black.opacity(0.05), lightGlass: .black.opacity(0.06))
    }

    /// The section that's open in a sidebar, and pressed buttons.
    var selection: Color {
        pick(dark: .white.opacity(0.10), darkGlass: .white.opacity(0.16), light: .black.opacity(0.07), lightGlass: .black.opacity(0.08))
    }

    /// The selected songs in a list. Soft, so the text on them keeps its colors.
    var selectedRow: Color {
        pick(dark: .white.opacity(0.15), darkGlass: .white.opacity(0.20), light: .black.opacity(0.10), lightGlass: .black.opacity(0.10))
    }

    /// A row under the pointer that opens or plays with one click.
    var hoveredRow: Color {
        pick(dark: .white.opacity(0.06), darkGlass: .white.opacity(0.08), light: .black.opacity(0.045), lightGlass: .black.opacity(0.045))
    }

    /// Sidebar icons.
    var icon: Color {
        pick(dark: Color(hex: 0xB9BCC3), darkGlass: Color(hex: 0xE6E8EC), light: Color(hex: 0x4A4D54), lightGlass: Color(hex: 0x2F3238))
    }

    /// The Silver accent: bright silver on black, graphite on silver.
    var silver: Color {
        pick(dark: Color(hex: 0xE9EBEF), darkGlass: .white, light: Color(hex: 0x1B1C1F), lightGlass: Color(hex: 0x111214))
    }

    /// Shuffle and repeat while they're on: an icy blue, easy to tell from the grey they have
    /// when off. (They used the accent, and the Silver accent next to grey looks almost the same.)
    var on: Color {
        pick(dark: Color(hex: 0x5EBBFF), darkGlass: Color(hex: 0x7CCBFF), light: Color(hex: 0x0A6FD8), lightGlass: Color(hex: 0x0560C4))
    }

    /// Notes that something isn't as it should be. A deeper orange in light mode, where the plain one is hard to read.
    var warning: Color {
        isDark ? .orange : Color(hex: 0xB4530A)
    }

    /// The empty part of a progress or volume bar.
    var track: Color {
        pick(dark: .white.opacity(0.16), darkGlass: .white.opacity(0.28), light: .black.opacity(0.12), lightGlass: .black.opacity(0.16))
    }

    /// The outline of a format chip ("FLAC 24/96").
    var chipBorder: Color {
        pick(dark: .white.opacity(0.30), darkGlass: .white.opacity(0.45), light: .black.opacity(0.25), lightGlass: .black.opacity(0.32))
    }

    /// Lyrics lines before and after the current one.
    var lyricPast: Color {
        pick(dark: Color(hex: 0xF4F5F7, opacity: 0.40), darkGlass: .white.opacity(0.55), light: Color(hex: 0x1B1C1F, opacity: 0.46), lightGlass: Color(hex: 0x111214, opacity: 0.50))
    }

    var lyricNext: Color {
        pick(dark: Color(hex: 0xF4F5F7, opacity: 0.64), darkGlass: .white.opacity(0.80), light: Color(hex: 0x1B1C1F, opacity: 0.72), lightGlass: Color(hex: 0x111214, opacity: 0.74))
    }

    var lyricCurrent: Color {
        isDark ? .white : Color(hex: 0x111214)
    }

    /// The window behind everything in the solid looks, Gallery and Studio: charcoal or white.
    var windowTop: Color { isDark ? Color(hex: 0x131417) : Color(hex: 0xFCFCFD) }
    var windowBottom: Color { isDark ? Color(hex: 0x131417) : Color(hex: 0xF8F8FA) }

    /// A panel, card or field on that window.
    var panel: Color { isDark ? Color(hex: 0x1E2025) : Color(hex: 0xEEF0F3) }

    var windowBackground: LinearGradient {
        LinearGradient(colors: [windowTop, windowBottom], startPoint: .top, endPoint: .bottom)
    }

    /// The floating player bar and the mini player in the solid looks.
    var bar: Color {
        isDark ? Color(hex: 0x18181B, opacity: 0.86) : Color.white.opacity(0.86)
    }

    var barShadow: Color {
        isDark ? .black.opacity(0.55) : Color(hex: 0x14161A, opacity: 0.16)
    }

    // MARK: Metal

    /// The play button: brushed silver in dark mode, graphite in light mode.
    var metal: LinearGradient {
        if isDark {
            return LinearGradient(stops: [
                .init(color: .white, location: 0),
                .init(color: Color(hex: 0xDADDE2), location: 0.48),
                .init(color: Color(hex: 0xA4A8B0), location: 1),
            ], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(stops: [
            .init(color: Color(hex: 0x60646C), location: 0),
            .init(color: Color(hex: 0x33363C), location: 0.5),
            .init(color: Color(hex: 0x1D1F23), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }

    /// The symbol on the metal button.
    var onMetal: Color {
        isDark ? Color(hex: 0x111214) : Color(hex: 0xF6F7F8)
    }

    /// The bright edge along the top of the metal.
    var metalHighlight: Color {
        isDark ? .white.opacity(0.9) : .white.opacity(0.28)
    }

    /// The dark edge along the bottom of the metal.
    var metalShade: Color {
        isDark ? .black.opacity(0.25) : .black.opacity(0.35)
    }

    var metalShadow: Color {
        isDark ? .black.opacity(0.55) : Color(hex: 0x14161A, opacity: 0.28)
    }

    /// The played part of a progress or volume bar.
    var fill: LinearGradient {
        isDark
            ? LinearGradient(colors: [Color(hex: 0x7D818A), Color(hex: 0xF4F5F7)], startPoint: .leading, endPoint: .trailing)
            : LinearGradient(colors: [Color(hex: 0x2A2D32), Color(hex: 0x80848C)], startPoint: .leading, endPoint: .trailing)
    }

    /// The round knob on a bar, lit from the top left.
    func knob(diameter: CGFloat) -> RadialGradient {
        let center = UnitPoint(x: 0.35, y: 0.3)
        let radius = diameter * 0.75
        if isDark {
            return RadialGradient(stops: [
                .init(color: .white, location: 0),
                .init(color: Color(hex: 0xB9BDC4), location: 0.7),
            ], center: center, startRadius: 0, endRadius: radius)
        }
        return RadialGradient(stops: [
            .init(color: .white, location: 0),
            .init(color: Color(hex: 0xC9CCD1), location: 0.6),
            .init(color: Color(hex: 0x9EA2A9), location: 1),
        ], center: center, startRadius: 0, endRadius: radius)
    }

    var knobEdge: Color {
        isDark ? .clear : .black.opacity(0.22)
    }

    var knobShadow: Color {
        isDark ? .black.opacity(0.6) : .black.opacity(0.25)
    }
}

/// A round button face in brushed metal: silver in dark mode, graphite in light mode. With
/// the From the cover accent it takes the song's color instead.
struct MetalDisc: View {
    let diameter: CGFloat
    let symbol: String
    /// The song's color, when the accent comes from the cover.
    var tint: Color?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        Image(systemName: symbol)
            .font(.system(size: diameter * 0.36, weight: .bold))
            .foregroundStyle(tint == nil ? palette.onMetal : (scheme == .dark ? Color.black : Color.white))
            // The play triangle looks off-center when centered by its box.
            .offset(x: symbol.hasPrefix("play") ? diameter * 0.035 : 0)
            .frame(width: diameter, height: diameter)
            .background {
                if let tint {
                    Circle()
                        .fill(tint)
                        .overlay {
                            Circle().fill(LinearGradient(colors: [.white.opacity(0.28), .clear, .black.opacity(0.12)],
                                                         startPoint: .top, endPoint: .bottom))
                        }
                } else {
                    Circle().fill(palette.metal)
                }
            }
            .overlay {
                Circle()
                    .strokeBorder(LinearGradient(stops: [
                        .init(color: palette.metalHighlight, location: 0),
                        .init(color: .clear, location: 0.35),
                        .init(color: .clear, location: 0.7),
                        .init(color: palette.metalShade, location: 1),
                    ], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .shadow(color: palette.metalShadow, radius: max(diameter * 0.16, 4), y: max(diameter * 0.11, 3))
            .contentShape(Circle())
    }
}

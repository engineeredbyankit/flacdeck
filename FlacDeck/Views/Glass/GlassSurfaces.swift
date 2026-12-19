import SwiftUI

// What the Liquid Glass look is made of: glass for the sidebar and the player bar, brushed silver
// for the few cards, and the round buttons on Home and in the cards.

extension View {
    /// A piece of Liquid Glass around this view, with a little of the song's color when the glass
    /// takes its color from the song.
    func glassSurface(cornerRadius: CGFloat) -> some View {
        modifier(GlassSurface(cornerRadius: cornerRadius))
    }

    /// A brushed silver card around this view. Inside it's always light, so what's on it is dark.
    func silverCard(cornerRadius: CGFloat = 18) -> some View {
        modifier(SilverCard(cornerRadius: cornerRadius))
    }
}

private struct GlassSurface: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder
    func body(content: Content) -> some View {
        #if DEBUG
        if Self.drawsPlain {
            plain(content)
        } else {
            glass(content)
        }
        #else
        glass(content)
        #endif
    }

    @ViewBuilder
    private func glass(_ content: Content) -> some View {
        if #available(macOS 26, *) {
            // The color is a sheet on the glass, not the glass's own tint: that one turns grey in light
            // mode and disappears while another app is in front.
            content
                .background(tint, in: .rect(cornerRadius: cornerRadius))
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
                .background {
                    if scheme == .light {
                        OuterShadow(cornerRadius: cornerRadius)
                    }
                }
                .overlay {
                    // On a bright window the glass's own edge is hard to see.
                    if scheme == .light {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(.black.opacity(0.09), lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            plain(content)
        }
    }

    /// Keeps the glass calm over bright covers scrolling under it, so its text always reads.
    private var tint: Color {
        let isDark = scheme == .dark
        let base = isDark ? Color(hex: 0x2A2E37) : .white
        guard settings.glassColor == .song, let song = theme.coverColor(for: scheme) else {
            return base.opacity(isDark ? 0.52 : 0.62)
        }
        return base.mix(with: song, amount: isDark ? 0.28 : 0.14).opacity(isDark ? 0.52 : 0.62)
    }

    private func plain(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return content
            .background {
                shape.fill(scheme == .dark ? Color(hex: 0x1E2128) : Color(hex: 0xEDEFF3))
                    .overlay(shape.fill(tint))
                    .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.14), radius: 16, y: 8)
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(scheme == .dark ? 0.34 : 0.9), .white.opacity(scheme == .dark ? 0.10 : 0.4)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
    }

    #if DEBUG
    /// Debug command `plainglass on`: glass drawn as a plain panel, for `shot`, which can't draw
    /// Liquid Glass.
    private static var drawsPlain: Bool { GlassDebug.shared.drawsPlain }
    #endif
}

/// A soft shadow around a piece of glass, with nothing behind the glass itself, where it would show
/// through as grey.
private struct OuterShadow: View {
    let cornerRadius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(.black)
            .shadow(color: Color(hex: 0x14161A, opacity: 0.16), radius: 14, y: 6)
            .overlay(shape.fill(.black).blendMode(.destinationOut))
            .compositingGroup()
            .allowsHitTesting(false)
    }
}

#if DEBUG
@Observable
final class GlassDebug {
    static let shared = GlassDebug()
    var drawsPlain = false
}
#endif

extension Color {
    /// `mix(with:by:)` is macOS 15 and later.
    func mix(with other: Color, amount: Double) -> Color {
        if #available(macOS 15, *) {
            return mix(with: other, by: amount)
        }
        return Color(nsColor: NSColor(self).blended(withFraction: amount, of: NSColor(other)) ?? NSColor(self))
    }
}

extension View {
    /// Liquid Glass: a page that scrolls as a whole fades out under the toolbar. The system draws a
    /// lighter strip with a line there, which cuts the window's color in two.
    func fadesUnderToolbar() -> some View {
        modifier(ToolbarFade())
    }
}

private struct ToolbarFade: ViewModifier {
    @Environment(AppSettings.self) private var settings

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26, *), settings.isGlass {
            content
                .scrollEdgeEffectHidden(true, for: .top)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .mask {
                    GeometryReader { geometry in
                        let toolbar = geometry.safeAreaInsets.top
                        VStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .black], startPoint: UnitPoint(x: 0.5, y: 0.25), endPoint: .bottom)
                                .frame(height: toolbar)
                            Color.black
                        }
                        .ignoresSafeArea()
                    }
                }
        } else {
            content
        }
    }
}

/// Brushed light silver. In light mode it's a shade deeper, so it stands out on the bright window.
private struct SilverCard: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let isDark = scheme == .dark
        content
            .environment(\.colorScheme, .light)
            .tint(theme.accent(for: .light, settings: settings))
            .background {
                shape
                    .fill(LinearGradient(stops: isDark ? Self.onDark : Self.onLight, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        // The song's color, as a breath on the metal.
                        shape
                            .fill(settings.glassColor == .song ? (theme.coverColor(for: .dark) ?? .clear) : .clear)
                            .opacity(isDark ? 0.24 : 0.20)
                    }
                    .overlay {
                        if let grain = Self.grain {
                            Image(decorative: grain, scale: 2)
                                .resizable(resizingMode: .tile)
                                .clipShape(shape)
                        }
                    }
                    .shadow(color: isDark ? .black.opacity(0.45) : Color(hex: 0x14161A, opacity: 0.16), radius: isDark ? 18 : 12, y: isDark ? 10 : 6)
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.25)], startPoint: .top, endPoint: .bottom),
                                   lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }

    private static let onDark: [Gradient.Stop] = [
        .init(color: Color(hex: 0xECEEF2), location: 0),
        .init(color: Color(hex: 0xCDD1D8), location: 0.42),
        .init(color: Color(hex: 0xB7BCC5), location: 0.78),
        .init(color: Color(hex: 0xC6CAD2), location: 1),
    ]
    private static let onLight: [Gradient.Stop] = [
        .init(color: Color(hex: 0xE2E5EA), location: 0),
        .init(color: Color(hex: 0xCCD0D8), location: 0.45),
        .init(color: Color(hex: 0xBDC2CC), location: 0.8),
        .init(color: Color(hex: 0xC9CDD5), location: 1),
    ]

    /// Fine horizontal lines, lighter and darker, like on brushed metal. Made once.
    private static let grain: CGImage? = {
        let width = 256, height = 192
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        var random = SystemRandomNumberGenerator()
        for y in 0..<height {
            let line = Double.random(in: -1...1, using: &random)
            var drift = 0.0
            for x in 0..<width {
                drift = drift * 0.96 + Double.random(in: -0.12...0.12, using: &random)
                let value = min(max(line * 0.75 + drift, -1), 1)
                let alpha = UInt8(abs(value) * 11)
                let index = (y * width + x) * 4
                let shade = value > 0 ? alpha : 0
                pixels[index] = shade
                pixels[index + 1] = shade
                pixels[index + 2] = shade
                pixels[index + 3] = alpha
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let data = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()
}

/// The buttons in Home's first row: the main one in metal, the other in an outline.
struct GlassActionStyle: ButtonStyle {
    var isMain = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let palette = Palette(scheme, glass: true)
        let shape = RoundedRectangle(cornerRadius: 17, style: .circular)
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(isMain ? palette.onMetal : palette.text)
            .padding(.horizontal, isMain ? 18 : 15)
            .frame(height: 34)
            .background {
                if isMain {
                    shape.fill(palette.metal)
                        .shadow(color: palette.metalShadow, radius: 6, y: 3)
                } else {
                    shape.fill(scheme == .dark ? Color.white.opacity(0.13) : Color.black.opacity(0.06))
                        .overlay(shape.strokeBorder(palette.line, lineWidth: 1))
                }
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A small button on a silver card.
struct SilverCapsuleStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .circular)
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Color(hex: 0x17181B))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(shape.fill(.white.opacity(configuration.isPressed ? 0.25 : 0.48)))
            .overlay(shape.strokeBorder(.white.opacity(0.65), lineWidth: 1))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.45)
    }
}

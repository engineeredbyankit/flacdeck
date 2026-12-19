import AppKit
import CoreGraphics
import Foundation
import Observation
import SwiftUI

/// An sRGB color as plain numbers, so it can be worked out off the main thread.
nonisolated struct RGB: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    /// "#RRGGBB", for the desktop widget.
    var hex: String {
        func byte(_ value: Double) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02lX%02lX%02lX", byte(red), byte(green), byte(blue))
    }

    /// Relative luminance, as WCAG defines it for contrast.
    var luminance: Double {
        func channel(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue)
    }

    func contrast(with other: Double) -> Double {
        let mine = luminance
        return (max(mine, other) + 0.05) / (min(mine, other) + 0.05)
    }
}

nonisolated struct HSL: Sendable {
    var hue: Double
    var saturation: Double
    var lightness: Double

    init(rgb: RGB) {
        let high = max(rgb.red, rgb.green, rgb.blue)
        let low = min(rgb.red, rgb.green, rgb.blue)
        lightness = (high + low) / 2
        let delta = high - low
        if delta < 0.000_1 {
            hue = 0
            saturation = 0
            return
        }
        saturation = lightness > 0.5 ? delta / (2 - high - low) : delta / (high + low)
        var h: Double
        if high == rgb.red {
            h = (rgb.green - rgb.blue) / delta + (rgb.green < rgb.blue ? 6 : 0)
        } else if high == rgb.green {
            h = (rgb.blue - rgb.red) / delta + 2
        } else {
            h = (rgb.red - rgb.green) / delta + 4
        }
        h /= 6
        hue = h
    }

    var rgb: RGB {
        if saturation < 0.000_1 {
            return RGB(red: lightness, green: lightness, blue: lightness)
        }
        let q = lightness < 0.5 ? lightness * (1 + saturation) : lightness + saturation - lightness * saturation
        let p = 2 * lightness - q
        func channel(_ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 1.0 / 2 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        return RGB(red: channel(hue + 1.0 / 3), green: channel(hue), blue: channel(hue - 1.0 / 3))
    }

    /// Moves the lightness until the color reads on a black (0) or white (1) background.
    func readable(onBackgroundLuminance background: Double, minimumContrast: Double) -> RGB {
        var candidate = self
        if background < 0.5 {
            candidate.lightness = max(candidate.lightness, 0.55)
            while candidate.rgb.contrast(with: background) < minimumContrast && candidate.lightness < 0.95 {
                candidate.lightness += 0.02
            }
        } else {
            candidate.lightness = min(candidate.lightness, 0.45)
            while candidate.rgb.contrast(with: background) < minimumContrast && candidate.lightness > 0.08 {
                candidate.lightness -= 0.02
            }
        }
        return candidate.rgb
    }
}

/// The two accent colors taken from a cover: a bright one that reads on black and a
/// deeper one that reads on white.
nonisolated struct CoverTint: Equatable, Sendable {
    var onDark: RGB
    var onLight: RGB
}

nonisolated enum CoverPalette {
    /// The cover's most vivid common color, made readable for each background.
    /// Nil for black-and-white covers, which keep the silver accent.
    static func tint(from image: CGImage) -> CoverTint? {
        let size = 32
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let data = context.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: size * size * 4)

        // Twelve hue buckets. Vivid pixels count more, grey and near-black/white ones not at all.
        var weights = [Double](repeating: 0, count: 12)
        var reds = [Double](repeating: 0, count: 12)
        var greens = [Double](repeating: 0, count: 12)
        var blues = [Double](repeating: 0, count: 12)
        for index in 0..<(size * size) {
            let red = Double(pixels[index * 4]) / 255
            let green = Double(pixels[index * 4 + 1]) / 255
            let blue = Double(pixels[index * 4 + 2]) / 255
            let hsl = HSL(rgb: RGB(red: red, green: green, blue: blue))
            guard hsl.saturation > 0.22, hsl.lightness > 0.12, hsl.lightness < 0.9 else { continue }
            let bucket = min(Int(hsl.hue * 12), 11)
            let weight = hsl.saturation * hsl.saturation
            weights[bucket] += weight
            reds[bucket] += red * weight
            greens[bucket] += green * weight
            blues[bucket] += blue * weight
        }
        guard let best = weights.indices.max(by: { weights[$0] < weights[$1] }), weights[best] > 4 else { return nil }
        let weight = weights[best]
        var hsl = HSL(rgb: RGB(red: reds[best] / weight, green: greens[best] / weight, blue: blues[best] / weight))
        hsl.saturation = min(max(hsl.saturation, 0.5), 0.9)
        return CoverTint(
            onDark: hsl.readable(onBackgroundLuminance: 0, minimumContrast: 5),
            onLight: hsl.readable(onBackgroundLuminance: 1, minimumContrast: 5)
        )
    }
}

/// The playing song's cover color, shared by every window. With the Silver accent it only
/// shows as the glow behind the artwork; with From the cover it's the accent too.
@Observable
final class ThemeModel {
    private(set) var tint: CoverTint?
    /// Called when the color changes, for the desktop widget.
    @ObservationIgnored var onTintChange: (() -> Void)?
    @ObservationIgnored private var path: String?
    @ObservationIgnored private var cache: [String: CoverTint] = [:]
    @ObservationIgnored private var plain = Set<String>()
    /// How much is missing from full opacity: nothing while the color fades in, after that a hair.
    private var hair = 0.0
    @ObservationIgnored private var settling: Task<Void, Never>?
    private static let fade = 0.5

    func update(for track: Track?) {
        guard let track else {
            path = nil
            return
        }
        guard track.path != path else { return }
        path = track.path
        let key = track.path
        if let cached = cache[key] {
            set(cached)
            return
        }
        if plain.contains(key) {
            set(nil)
            return
        }
        Task {
            let image = await ArtworkStore.shared.cgImage(for: track, pixelSize: 96)
            let result = await Task.detached(priority: .utility) { () -> CoverTint? in
                guard let image else { return nil }
                return CoverPalette.tint(from: image)
            }.value
            if let result {
                cache[key] = result
            } else {
                plain.insert(key)
            }
            if path == key {
                set(result)
            }
        }
    }

    private func set(_ newTint: CoverTint?) {
        guard newTint != tint else { return }
        withAnimation(.easeInOut(duration: Self.fade)) {
            tint = newTint
            hair = 0
        }
        onTintChange?()
        settle()
    }

    /// Gives everything its color once more when the fade is over. macOS can lose track of an icon
    /// or a name (seen in 27.2 after the window was resized during a fade): it draws the first step
    /// of every fade after that and not the others, and the icon stayed in the last song's color.
    /// The very same color would draw nothing new, so it's a hair less opaque.
    private func settle() {
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .seconds(Self.fade + 0.05))
            if !Task.isCancelled {
                hair = 1 / 2048
            }
        }
    }

    /// The cover's color for this appearance, if the cover has one.
    func coverColor(for scheme: ColorScheme) -> Color? {
        tint.map { (scheme == .dark ? $0.onDark : $0.onLight).color.opacity(1 - hair) }
    }

    /// The accent: silver, or the cover's color when the setting asks for it and the cover has one.
    func accent(for scheme: ColorScheme, settings: AppSettings) -> Color {
        if settings.usesCoverColors, let color = coverColor(for: scheme) {
            return color
        }
        return Palette(scheme, glass: settings.isGlass).silver.opacity(1 - hair)
    }

    /// The silver accent as the widget needs it: one color for black, one for silver.
    static let silver = CoverTint(onDark: RGB(red: 0.914, green: 0.922, blue: 0.937),
                                  onLight: RGB(red: 0.106, green: 0.110, blue: 0.122))

    /// The accent for dark and light backgrounds, for the desktop widget.
    func accentPair(settings: AppSettings) -> CoverTint {
        if settings.usesCoverColors, let tint {
            return tint
        }
        return Self.silver
    }
}

/// Puts the accent on everything inside, as `.tint`.
struct SongTint: ViewModifier {
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.tint(theme.accent(for: scheme, settings: settings))
    }
}

private struct QuietTint: ViewModifier {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.tint(Palette(scheme, glass: settings.isGlass).silver)
    }
}

private struct SwitchTint: ViewModifier {
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let isSilver = !settings.usesCoverColors || theme.coverColor(for: scheme) == nil
        content.tint(isSilver && scheme == .dark ? Color(hex: 0x7F8691) : theme.accent(for: scheme, settings: settings))
    }
}

/// The window behind everything: pure black, silver, or Liquid Glass that shows the desktop.
struct WindowBackground: ViewModifier {
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder
    func body(content: Content) -> some View {
        let palette = Palette(scheme)
        if #available(macOS 15, *) {
            if settings.isGlass {
                content.containerBackground(for: .window) {
                    GlassBackground(songColor: settings.glassColor == .song ? theme.coverColor(for: scheme) : nil,
                                    isSong: settings.glassColor == .song)
                }
            } else {
                content.containerBackground(palette.windowBackground, for: .window)
            }
        } else {
            content.background {
                palette.windowBackground
                    .ignoresSafeArea()
            }
        }
    }
}

/// The Liquid Glass window: nearly black, with some of the desktop's color at the top, fading out
/// further down. In light mode the same on white. Unlike SwiftUI's materials it stays glass when
/// another app is in front (macOS flattens those to grey).
struct GlassBackground: View {
    /// The playing song's color, when the glass takes its color from the song and the cover has one.
    var songColor: Color?
    /// The glass color is set to the playing song, so the desktop stays further back.
    var isSong = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let isDark = scheme == .dark
        let wash: Color = isDark ? .black : .white
        let top = isDark ? (isSong ? 0.80 : 0.52) : (isSong ? 0.72 : 0.42)
        let rest = isDark ? 0.955 : 0.86
        ZStack {
            VisualEffect()
            VStack(spacing: 0) {
                LinearGradient(stops: [
                    .init(color: wash.opacity(top), location: 0),
                    .init(color: wash.opacity(top + (rest - top) * 0.62), location: 0.5),
                    .init(color: wash.opacity(rest), location: 1),
                ], startPoint: .top, endPoint: .bottom)
                .frame(height: 400)
                wash.opacity(rest)
            }
            if isSong {
                ZStack {
                    // One color with a mask each, so a new song's color fades in over the old one.
                    song.opacity(isDark ? 0.42 : 0.30)
                        .mask(RadialGradient(colors: [.black, .clear], center: UnitPoint(x: 0.22, y: 0), startRadius: 0, endRadius: 620))
                    song.opacity(isDark ? 0.26 : 0.20)
                        .hueRotation(.degrees(38))
                        .mask(RadialGradient(colors: [.black, .clear], center: UnitPoint(x: 0.80, y: 0.02), startRadius: 0, endRadius: 520))
                    song.opacity(isDark ? 0.14 : 0.10)
                        .mask(RadialGradient(colors: [.black, .clear], center: UnitPoint(x: 0.6, y: 1.05), startRadius: 0, endRadius: 420))
                }
                .animation(.easeInOut(duration: 1.2), value: songColor)
            }
        }
    }

    private var song: Color { songColor ?? .clear }
}

struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

/// Reaches the AppKit window a SwiftUI view is in, to set what SwiftUI can't.
struct WindowConfigurator: NSViewRepresentable {
    let configure: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window {
                configure(window)
            }
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        if let window = view.window {
            configure(window)
        }
    }
}

/// Sheets match the window: frosted with Liquid Glass, solid black or silver otherwise.
struct SheetBackground: ViewModifier {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        if settings.isGlass {
            content.presentationBackground(.regularMaterial)
        } else {
            content.presentationBackground(Palette(scheme).windowTop)
        }
    }
}

extension View {
    func songTint() -> some View {
        modifier(SongTint())
    }

    /// For macOS's own buttons and menus: silver with every accent. In the song's color they'd be
    /// hard to read on glass that has the song's color too.
    func quietTint() -> some View {
        modifier(QuietTint())
    }

    /// For switches and checkboxes: the accent. macOS puts a white knob or mark on them, which the
    /// Silver accent hardly shows in dark mode. There it's a deeper silver.
    func switchTint() -> some View {
        modifier(SwitchTint())
    }

    func windowBackground() -> some View {
        modifier(WindowBackground())
    }

    func sheetBackground() -> some View {
        modifier(SheetBackground())
    }

    /// Lists and tables let the window background show (black, silver or glass).
    func clearScrollBackground() -> some View {
        scrollContentBackground(.hidden)
    }

    /// Rows fade out at the top of their list instead of being cut off under what's above it. A
    /// List starts with that much free space, so nothing is faded before it's scrolled.
    func fadesAtTop(_ height: CGFloat = 10) -> some View {
        mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
                Color.black
            }
            .ignoresSafeArea(edges: .bottom)
        }
    }

    /// The same for a ScrollView under a page's header: it gets the free space the fade needs, and
    /// what's in it stays 4 points below the header's own space.
    func fadesUnderHeader() -> some View {
        safeAreaPadding(.top, 10)
            .fadesAtTop()
            .padding(.top, -6)
    }

    /// The cover's color as a soft glow behind artwork (a plain shadow when it has none).
    func coverGlow(_ color: Color?, scheme: ColorScheme, radius: CGFloat = 45, y: CGFloat = 30) -> some View {
        let glow = color.map { $0.opacity(scheme == .dark ? 0.24 : 0.30) }
            ?? (scheme == .dark ? Color.black.opacity(0.6) : Color(hex: 0x14161A, opacity: 0.22))
        return shadow(color: glow, radius: radius, y: y)
    }
}

// MARK: Metal controls

/// Presses in a little and dims when off.
struct MetalPressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .opacity(isEnabled ? 1 : 0.45)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// The play and pause button.
struct PlayPauseButton: View {
    let diameter: CGFloat
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            player.togglePlayPause()
        } label: {
            MetalDisc(diameter: diameter,
                      symbol: player.isPlaying ? "pause.fill" : "play.fill",
                      tint: settings.usesCoverColors ? theme.coverColor(for: scheme) : nil)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(MetalPressStyle())
        .disabled(!player.hasQueue)
        .help(player.isPlaying ? "Pause" : "Play")
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
    }
}

/// A thin bar for progress or volume: silver fill (or the song's color) and an optional
/// metal knob. Click or drag anywhere on it to set the value.
struct MetalBar: View {
    @Binding var value: Double
    var height: CGFloat = 3
    /// The knob's size; 0 shows it only while the pointer is over the bar.
    var knob: CGFloat = 0
    var accessibilityName = "Value"
    var accessibilityText: (Double) -> String = { "\(Int(($0 * 100).rounded())) percent" }
    var onEditingChanged: (Bool) -> Void = { _ in }
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false
    @State private var dragging = false

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        let knobSize = knob > 0 ? knob : 11
        let showsKnob = isEnabled && (knob > 0 || hovering || dragging)
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let x = width * min(max(value, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.track)
                    .frame(height: height)
                Capsule()
                    .fill(fillStyle(palette))
                    .frame(width: x, height: height)
                if showsKnob {
                    Circle()
                        .fill(palette.knob(diameter: knobSize))
                        .overlay(Circle().strokeBorder(palette.knobEdge, lineWidth: 1))
                        .shadow(color: palette.knobShadow, radius: 1.5, y: 1)
                        .frame(width: knobSize, height: knobSize)
                        .offset(x: x - knobSize / 2)
                }
            }
            .frame(width: width, height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard isEnabled else { return }
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                        }
                        value = min(max(drag.location.x / width, 0), 1)
                    }
                    .onEnded { drag in
                        guard dragging else { return }
                        value = min(max(drag.location.x / width, 0), 1)
                        dragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: max(knobSize, height) + 6)
        .onHover { hovering = $0 }
        .accessibilityElement()
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(accessibilityText(value))
        .accessibilityAdjustableAction { direction in
            onEditingChanged(true)
            switch direction {
            case .increment: value = min(value + 0.05, 1)
            case .decrement: value = max(value - 0.05, 0)
            @unknown default: break
            }
            onEditingChanged(false)
        }
    }

    private func fillStyle(_ palette: Palette) -> AnyShapeStyle {
        if settings.usesCoverColors, let color = theme.coverColor(for: scheme) {
            return AnyShapeStyle(color)
        }
        return AnyShapeStyle(palette.fill)
    }
}

/// How far the song is. Dragging shows where it will jump; letting go jumps there.
struct SongProgressBar: View {
    var height: CGFloat = 3
    var knob: CGFloat = 0
    /// Called while dragging with the time under the pointer, nil when done.
    var onScrub: (Double?) -> Void = { _ in }
    @Environment(PlayerController.self) private var player
    @State private var scrubbing = false
    @State private var fraction: Double = 0

    var body: some View {
        MetalBar(value: Binding(get: { scrubbing ? fraction : playedFraction },
                                set: { fraction = $0; if scrubbing { onScrub($0 * player.duration) } }),
                 height: height,
                 knob: knob,
                 accessibilityName: "Song position",
                 accessibilityText: { Format.time($0 * player.duration) }) { editing in
            if editing {
                fraction = playedFraction
                scrubbing = true
                onScrub(fraction * player.duration)
            } else {
                scrubbing = false
                player.seek(to: fraction * player.duration)
                onScrub(nil)
            }
        }
        .disabled(player.currentTrack == nil || player.duration <= 0)
    }

    private var playedFraction: Double {
        player.duration > 0 ? min(max(player.position / player.duration, 0), 1) : 0
    }
}

/// The volume bar with the speaker on its left (and a louder one on its right when `wide`).
struct VolumeBar: View {
    var knob: CGFloat = 11
    var wide = false
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var player = player
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 8) {
            Button {
                player.toggleMute()
            } label: {
                Image(systemName: player.volume == 0 ? "speaker.slash.fill" : "speaker.fill")
                    .font(.system(size: 11))
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(player.volume == 0 ? "Unmute" : "Mute")
            MetalBar(value: $player.volume, height: 3, knob: knob, accessibilityName: "Volume")
            if wide {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 12))
            }
        }
        .foregroundStyle(palette.secondaryText)
        .help(player.usesOutputVolume
            ? "Volume. 100% plays the file untouched."
            : "FlacDeck's own volume (the Mac can't set this output's). 100% plays the file untouched. Below that, the music is dithered to the output's bit depth.")
    }
}

/// "FLAC 24/96" in a thin outline.
struct FormatChip: View {
    let text: String
    var small = false
    /// Orange: the output can't play this song's sample rate, so macOS converts it.
    var warning = false
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        Text(text)
            .font(.system(size: small ? 10 : 11, weight: .bold))
            .tracking(0.2)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, small ? 6 : 7)
            .padding(.vertical, small ? 2 : 3)
            .foregroundStyle(warning ? palette.warning : palette.text)
            .overlay {
                RoundedRectangle(cornerRadius: small ? 5 : 6, style: .continuous)
                    .strokeBorder(warning ? palette.warning.opacity(0.7) : palette.chipBorder, lineWidth: 1)
            }
    }
}

/// A song's format in a list: in an outline when it's hi-res, so those stand out, else plain grey.
struct FormatLabel: View {
    let track: Track
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if track.isHiRes {
            FormatChip(text: track.formatSummary, small: true)
        } else {
            Text(track.formatSummary)
                .font(.system(size: 11))
                .foregroundStyle(Palette(scheme, glass: settings.isGlass).secondaryText)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6)
        }
    }
}

/// The format chip for the playing song, with what the output does in its tooltip.
struct PlayingFormatChip: View {
    let track: Track
    var small = false
    @Environment(PlayerController.self) private var player

    var body: some View {
        FormatChip(text: track.formatSummary, small: small, warning: player.rateNote != nil)
            .help(outputHelp)
    }

    private var outputHelp: String {
        if let note = player.rateNote {
            return note
        }
        if player.outputName.isEmpty {
            return track.formatSummary
        }
        return "Playing on \(player.outputName) at \(Format.sampleRate(player.outputSampleRate))"
    }
}

// MARK: Pages

/// "‹ Artists" at the top left of a page opened from a list or a folder: back one step.
struct BackButton: View {
    let title: String
    /// Where the page isn't in a navigation stack: what going back does.
    var action: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        Button {
            if let action {
                action()
            } else {
                dismiss()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .bold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(palette.secondaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(palette.field))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Back to \(title)")
        .accessibilityLabel("Back to \(title)")
    }
}

/// The big title at the top of a page, with a count under it and buttons on the right.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle = ""
    @ViewBuilder var trailing: () -> Trailing
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(alignment: .bottom, spacing: 24) {
            Group {
                if settings.look == .gallery {
                    // The count next to the title where there's room, under it where there isn't.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 12) { titles(palette) }
                        VStack(alignment: .leading, spacing: 2) { titles(palette) }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) { titles(palette) }
                }
            }
            // The title first, then the controls have all the rest.
            .layoutPriority(1)
            Spacer(minLength: 0)
            trailing()
        }
        .foregroundStyle(palette.text)
    }

    @ViewBuilder
    private func titles(_ palette: Palette) -> some View {
        Text(title)
            .font(.system(size: settings.look.page.titleSize, weight: .bold))
            .tracking(settings.look.page.titleTracking)
            .lineLimit(1)
        if !subtitle.isEmpty {
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)
        }
    }
}

/// A heading inside a page: "Albums", "Songs".
struct SectionHeading: View {
    let title: String
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Palette(scheme, glass: settings.isGlass).text)
            .accessibilityAddTraits(.isHeader)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String = "") {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A small speaker after a playlist in the sidebar while the music plays from it: sound
/// waves while it plays, a plain speaker while it's paused.
struct PlayingMark: View {
    let context: PlayContext
    @Environment(PlayerController.self) private var player

    var body: some View {
        if player.context == context, player.currentTrack != nil {
            Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.tint)
                .accessibilityLabel(player.isPlaying ? "Playing" : "Paused")
                .help(player.isPlaying ? "Playing from this playlist" : "Paused in this playlist")
        }
    }
}

/// The same mark as a round badge on a cover (a playlist's tile on Home).
struct PlayingBadge: View {
    let context: PlayContext
    @Environment(PlayerController.self) private var player

    var body: some View {
        if player.context == context, player.currentTrack != nil {
            Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Circle().fill(.black.opacity(0.6)))
                .padding(7)
                .accessibilityLabel(player.isPlaying ? "Playing" : "Paused")
                .help(player.isPlaying ? "Playing from this playlist" : "Paused in this playlist")
        }
    }
}

/// A small search field at the top of a page that narrows the page's own list (Artists,
/// Albums). Esc or the x clears it.
struct FilterField: View {
    let prompt: String
    @Binding var text: String
    var maxWidth: CGFloat = 220
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.secondaryText)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .onExitCommand {
                    text = ""
                }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .help("Clear")
                .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 9)
        .frame(minWidth: 140, idealWidth: 140, maxWidth: maxWidth)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.field))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(prompt)
    }
}

/// Matching for the page search fields: every word typed has to appear, ignoring case and
/// accents, so "arijit" finds "Arijit Singh" and "beyonce" finds "Beyoncé".
nonisolated enum TextFilter {
    static func terms(_ query: String) -> [String] {
        fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matches(_ text: String, _ terms: [String]) -> Bool {
        let folded = fold(text)
        return terms.allSatisfy { folded.contains($0) }
    }

    /// "12 artists", or "3 of 12 artists" while a search narrows the list.
    static func count(shown: Int, total: Int, filtering: Bool, one: String, many: String) -> String {
        let noun = total == 1 ? one : many
        return filtering ? "\(shown) of \(total) \(noun)" : "\(total) \(noun)"
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

/// Play and Shuffle at the top of a page: a small capsule with an outline.
struct CapsuleButtonStyle: ButtonStyle {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        configuration.label
            .font(.system(size: 13))
            // Never "Shuf…": a long title beside the buttons gets shorter instead.
            .fixedSize()
            .foregroundStyle(palette.text)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(configuration.isPressed ? palette.selection : palette.card))
            .overlay(Capsule().strokeBorder(palette.line, lineWidth: 1))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.4)
    }
}

/// Play and Shuffle for a list of songs.
struct PlayShuffleButtons: View {
    let tracks: [Track]
    let context: PlayContext?
    @Environment(PlayerController.self) private var player

    var body: some View {
        HStack(spacing: 8) {
            Button {
                player.play(tracks, startAt: 0, shuffled: false, context: context)
            } label: {
                Label("Play", systemImage: "play.fill")
            }
            .modifier(PageButtonLook(primary: true))
            Button {
                player.shufflePlay(tracks, context: context)
            } label: {
                Label("Shuffle", systemImage: "shuffle")
            }
            .modifier(PageButtonLook())
        }
        .disabled(tracks.isEmpty)
    }
}

/// The buttons at the top of a page: the outlined capsule, or Gallery's filled ones.
struct PageButtonLook: ViewModifier {
    var primary = false
    @Environment(AppSettings.self) private var settings

    func body(content: Content) -> some View {
        if settings.look == .gallery {
            content.buttonStyle(GalleryPillStyle(primary: primary))
        } else {
            content.buttonStyle(CapsuleButtonStyle())
        }
    }
}

// MARK: Choices

/// A round check mark in front of a row, like the ones in Settings. A click anywhere on the row
/// switches it.
struct CheckRowStyle: ToggleStyle {
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(configuration.isOn ? palette.text : palette.secondaryText.opacity(0.7))
                    .frame(width: 20)
                configuration.label
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// One choice in a SegmentedChoice: a word, a symbol, or both.
struct ChoiceOption<Value: Hashable> {
    let value: Value
    var title: String?
    var symbol: String?
    var help: String?
}

/// A row of choices where one is on. Plain (the Folders grid or list toggle) or metal (the
/// choices in Settings, where the one that's on is brushed silver or graphite).
struct SegmentedChoice<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [ChoiceOption<Value>]
    var metal = false
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let isOn = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    HStack(spacing: 5) {
                        if let symbol = option.symbol {
                            Image(systemName: symbol)
                                .font(.system(size: 12, weight: .medium))
                        }
                        if let title = option.title {
                            Text(title)
                                .font(.system(size: 12, weight: isOn ? .semibold : .regular))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(foreground(isOn: isOn, palette: palette))
                    .padding(.horizontal, option.title == nil ? 0 : 12)
                    .frame(minWidth: option.title == nil ? 36 : nil)
                    .frame(height: 26)
                    .background {
                        if isOn {
                            segmentBackground(palette)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(option.help ?? option.title ?? "")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(palette.field))
        .animation(.easeOut(duration: 0.15), value: selection)
    }

    private func foreground(isOn: Bool, palette: Palette) -> Color {
        guard isOn else { return metal ? palette.text : palette.secondaryText }
        return metal ? palette.onMetal : palette.text
    }

    @ViewBuilder
    private func segmentBackground(_ palette: Palette) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        if metal {
            shape
                .fill(palette.metal)
                .shadow(color: .black.opacity(scheme == .dark ? 0.6 : 0.25), radius: 1, y: 1)
        } else if scheme == .dark {
            shape.fill(Color.white.opacity(0.18))
        } else {
            shape
                .fill(Color.white)
                .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
        }
    }
}

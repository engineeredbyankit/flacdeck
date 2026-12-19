import AppIntents
import SwiftUI
import WidgetKit

/// The desktop widget: the song FlacDeck is playing, with its controls, a progress bar you can
/// click to jump, Up Next, and a list of playlists to shuffle. The buttons
/// (Shared/PlaybackIntents.swift) run inside FlacDeck, starting it if it isn't running.
@main
struct FlacDeckWidgets: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
    }
}

struct NowPlayingWidget: Widget {
    let kind = "FlacDeckNowPlaying"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NowPlayingProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
        }
        .configurationDisplayName("Now Playing")
        .description("The song FlacDeck is playing, with play, pause and skip, and your playlists to shuffle. Works even when FlacDeck is closed.")
        .supportedFamilies([.systemMedium, .systemSmall, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

// MARK: Buttons

/// In the widget, a button only sends FlacDeck a message. macOS normally runs the buttons
/// inside FlacDeck instead (they're audio playback intents), starting it if needed.
enum WidgetCommandRunner {
    static func run(_ command: WidgetCommand) async {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.engineeredbyankit.flacdeck.widget.command"),
            object: command.message, userInfo: nil, deliverImmediately: true)
    }
}

/// Opens or closes the playlist list. It only changes the widget, so it runs in the widget.
struct ShowPlaylistsIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Playlists"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        WidgetUIState.togglePlaylists()
        return .result()
    }
}

// MARK: Looks

/// The widget's colors. macOS draws widgets in two ways:
///
/// - In full color, like in the widget gallery, and on the desktop while it's in front.
/// - In one color, on the desktop while a window is in front, and always with some widget styles.
///   Then only how see-through something is still counts, and only pictures keep their colors.
///   So what makes FlacDeck FlacDeck (the metal, the covers, the logo, the blue) is in pictures.
///
/// In both, the desktop can have macOS's own glass behind the widget in place of
/// `WidgetBackground`. That glass is dark or light like the Mac, so the widget is too.
struct WidgetLook {
    let scheme: ColorScheme
    let isOneColor: Bool
    /// Off in the styles that draw pictures in one color too: the monochrome one, and all but
    /// full color before macOS 15. There everything is drawn flat.
    let keepsPictures: Bool
    /// On `WidgetBackground`, not on macOS's glass.
    let hasOwnBackground: Bool

    init(scheme: ColorScheme, mode: WidgetRenderingMode, hasOwnBackground: Bool) {
        self.scheme = scheme
        self.hasOwnBackground = hasOwnBackground
        isOneColor = mode != .fullColor
        if #available(macOS 15, *) {
            keepsPictures = mode != .vibrant
        } else {
            keepsPictures = mode == .fullColor
        }
    }

    var isDark: Bool { scheme == .dark }
    private var palette: Palette { Palette(scheme, glass: true) }
    /// White on white wouldn't show.
    private var isOnWhite: Bool { hasOwnBackground && !isDark && !isOneColor }

    var text: Color { isOneColor ? .white : palette.text }
    /// Artists and times.
    var secondary: Color { isOneColor ? .white.opacity(0.68) : palette.secondaryText }
    /// Shuffle and repeat while they're on.
    var on: Color { palette.on }
    /// A button or a playlist on the glass.
    var pane: Color {
        if isOneColor { return .white.opacity(0.16) }
        return isDark ? .white.opacity(0.13) : (isOnWhite ? .black.opacity(0.05) : .white.opacity(0.55))
    }
    /// The playlist the music plays from.
    var brightPane: Color {
        if isOneColor { return .white.opacity(0.32) }
        return isDark ? .white.opacity(0.26) : (isOnWhite ? .black.opacity(0.13) : .white.opacity(0.9))
    }
    /// The part of the song that's still to come, on the progress bar.
    var track: Color { isOneColor ? .white.opacity(0.28) : (isDark ? .white.opacity(0.22) : .black.opacity(0.15)) }
    var chipBorder: Color { isOneColor ? .white.opacity(0.5) : palette.chipBorder }

    /// The light on the edge of a piece of glass: bright at the top left, a glint at the bottom right.
    var rim: LinearGradient {
        let strong = isDark || isOneColor ? 0.42 : 0.95, weak = isDark || isOneColor ? 0.08 : 0.35
        return LinearGradient(stops: [
            .init(color: .white.opacity(strong), location: 0),
            .init(color: .white.opacity(weak), location: 0.4),
            .init(color: .white.opacity(weak * 0.8), location: 0.7),
            .init(color: .white.opacity(strong * 0.6), location: 1),
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Where macOS doesn't put its own glass behind the widget: FlacDeck's nearly black, with the
/// song's color at the top when the glass takes its color from the song. In light mode nearly
/// white.
struct WidgetBackground: View {
    let look: WidgetLook
    let glow: Color?

    var body: some View {
        ZStack {
            LinearGradient(colors: look.isDark ? [Color(hex: 0x24272E), Color(hex: 0x0C0D10)] : [Color(hex: 0xFCFCFD), Color(hex: 0xE3E6EB)],
                           startPoint: .top, endPoint: .bottom)
            if let glow {
                GeometryReader { geometry in
                    let reach = max(geometry.size.width, geometry.size.height)
                    RadialGradient(colors: [glow.opacity(look.isDark ? 0.46 : 0.32), glow.opacity(0)],
                                   center: UnitPoint(x: 0.15, y: 0), startRadius: 0, endRadius: reach * 0.95)
                    RadialGradient(colors: [glow.opacity(look.isDark ? 0.24 : 0.18), glow.opacity(0)],
                                   center: UnitPoint(x: 0.95, y: 0.1), startRadius: 0, endRadius: reach * 0.6)
                        .hueRotation(.degrees(38))
                }
            }
            ContainerRelativeShape()
                .strokeBorder(look.rim, lineWidth: 1)
        }
    }
}

/// Something drawn as a picture first, so it keeps its colors where macOS draws widgets in one.
struct ColorPicture<Content: View>: View {
    let size: CGSize
    let scheme: ColorScheme
    /// Room around it, for its shadow.
    var bleed: CGFloat = 0
    @ViewBuilder var content: () -> Content

    var body: some View {
        if let image {
            Image(decorative: image, scale: Self.scale)
                .keepsColors()
                .padding(-bleed)
        } else {
            content()
                .frame(width: size.width, height: size.height)
        }
    }

    /// As sharp as a Retina display, and no more: macOS turns down widgets with too large pictures.
    private static var scale: CGFloat { 2 }

    private var image: CGImage? {
        let renderer = ImageRenderer(content: content()
            .frame(width: size.width, height: size.height)
            .padding(bleed)
            .environment(\.colorScheme, scheme))
        renderer.scale = Self.scale
        return renderer.cgImage
    }
}

extension Image {
    /// In the styles where macOS draws widgets in one color, this picture keeps its own.
    @ViewBuilder
    func keepsColors() -> some View {
        if #available(macOS 15, *) {
            widgetAccentedRenderingMode(.fullColor)
        } else {
            self
        }
    }
}

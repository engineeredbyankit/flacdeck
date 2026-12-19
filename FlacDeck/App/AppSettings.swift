import AppKit
import Foundation
import Observation

nonisolated enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// FlacDeck's three looks (Settings → Appearance → Look). Each has its own layout, in Views/Glass,
/// Views/Gallery and Views/Studio; the pages' lists and everything under them are shared.
nonisolated enum WindowStyle: String, CaseIterable, Identifiable, Sendable {
    /// Black and Liquid Glass, with a sidebar and a floating player bar. The default on macOS 26
    /// and later, which it needs.
    case glass
    /// The player in a panel on the left, the sections along the top, big titles. Solid. The
    /// default before macOS 26.
    case gallery
    /// Small section icons on the left, the player and Up Next always on the right. Solid.
    case studio

    /// The saved choice. Up to 1.3 there was one solid look, "standard": Gallery took its place.
    init?(saved: String?) {
        self.init(rawValue: saved == "standard" ? "gallery" : saved ?? "")
    }

    /// The looks this Mac can show.
    static var available: [WindowStyle] {
        AppSettings.glassAvailable ? allCases : [.gallery, .studio]
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .glass: "Liquid Glass"
        case .gallery: "Gallery"
        case .studio: "Studio"
        }
    }
}

/// Where the Liquid Glass look takes its color from.
nonisolated enum GlassColor: String, CaseIterable, Identifiable, Sendable {
    /// The desktop picture behind the window. The default.
    case wallpaper
    /// The playing song's cover.
    case song

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wallpaper: "From your wallpaper"
        case .song: "From the playing song"
        }
    }
}

/// Where the accent color comes from.
nonisolated enum AccentStyle: String, CaseIterable, Identifiable, Sendable {
    /// Silver, like the icon. The default.
    case silver
    /// The playing song's cover.
    case cover

    var id: String { rawValue }

    var title: String {
        switch self {
        case .silver: "Silver"
        case .cover: "From the cover"
        }
    }
}

/// The two ways to show what's on a page.
nonisolated enum PageLayout: String, CaseIterable, Sendable {
    case grid
    case list
}

/// The pages that have both, with a toggle at the top (LayoutToggle).
nonisolated enum LayoutPage: String, CaseIterable, Sendable {
    case folders
    case albums
    case artists
    case playlists

    /// Where its choice is saved.
    fileprivate var key: String {
        switch self {
        case .folders: "folderLayout"
        case .albums: "albumLayout"
        case .artists: "artistLayout"
        case .playlists: "playlistLayout"
        }
    }
}

/// Choices that stay between launches. The Settings window and the toolbar buttons change them.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    var appearance: AppearanceMode {
        didSet {
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            applyAppearance()
            onLookChange?()
        }
    }

    var windowStyle: WindowStyle {
        didSet {
            defaults.set(windowStyle.rawValue, forKey: Keys.windowStyle)
            onLookChange?()
        }
    }

    /// Where the Liquid Glass look takes its color from.
    var glassColor: GlassColor {
        didSet {
            defaults.set(glassColor.rawValue, forKey: Keys.glassColor)
            onLookChange?()
        }
    }

    /// Silver, or the color of the playing song's cover for buttons, progress and lyrics.
    var accent: AccentStyle {
        didSet {
            defaults.set(accent.rawValue, forKey: Keys.accent)
            onLookChange?()
        }
    }

    var usesCoverColors: Bool { accent == .cover }

    /// Liquid Glass needs macOS 26.
    nonisolated static var glassAvailable: Bool {
        if #available(macOS 26, *) {
            return true
        }
        return false
    }

    /// The look in use: the setting, or Gallery where Liquid Glass isn't available.
    var look: WindowStyle {
        windowStyle == .glass && !Self.glassAvailable ? .gallery : windowStyle
    }

    var isGlass: Bool { look == .glass }

    /// Watch the music folders and pick up added, removed or changed songs on their own.
    var watchFolder: Bool {
        didSet { defaults.set(watchFolder, forKey: Keys.watchFolder) }
    }

    /// Settings → Sound: FlacDeck has the output to itself while a song plays (hog mode).
    var exclusiveMode: Bool {
        didSet { defaults.set(exclusiveMode, forKey: Keys.exclusiveMode) }
    }

    /// Settings → Sound: seconds of silence before a song after the output changes rate, for
    /// DACs that need a moment to lock to it. 0 (off) by default.
    var rateChangeSilence: Double {
        didSet { defaults.set(rateChangeSilence, forKey: Keys.rateChangeSilence) }
    }
    static let rateChangeSilenceChoices: [Double] = [0, 0.25, 0.5, 1, 2]

    /// Settings → Playback → Crossfade, in seconds. 0 is off, the default.
    var crossfade: Double {
        didSet { defaults.set(crossfade, forKey: Keys.crossfade) }
    }
    static let crossfadeChoices: [Double] = [0, 2, 4, 6, 8, 10, 12]

    /// Settings → Equalizer. Off by default.
    var equalizer: EqualizerSettings {
        didSet {
            defaults.set(equalizer.isOn, forKey: Keys.equalizerOn)
            defaults.set(equalizer.bands, forKey: Keys.equalizerBands)
            defaults.set(equalizer.bass, forKey: Keys.equalizerBass)
            defaults.set(equalizer.treble, forKey: Keys.equalizerTreble)
        }
    }

    /// The equalizer settings saved as presets, in the order they were made.
    var equalizerPresets: [EqualizerPreset] {
        didSet { defaults.set(try? JSONEncoder().encode(equalizerPresets), forKey: Keys.equalizerPresets) }
    }

    /// Adds what's in the files to your presets. Returns a line about how it went, and the
    /// preset when it was a single one.
    func importEqualizerPresets(from urls: [URL]) -> (note: String, only: EqualizerPreset?) {
        var added: [EqualizerPreset] = []
        var unread: [String] = []
        var refused: [String] = []
        var furthest = 0.0
        for url in urls {
            let result = EqualizerImport.read(url)
            if result.found.isEmpty, result.refused.isEmpty { unread.append("“\(url.lastPathComponent)”") }
            refused += result.refused.map { "“\($0.name)” wasn't imported: it \($0.reason)." }
            for item in result.found {
                var preset = item.preset
                furthest = max(furthest, item.error)
                // The same one again isn't added twice. A different one with the same name gets a number.
                let base = preset.name
                var number = 2
                while let other = equalizerPresets.first(where: { $0.name == preset.name }), other != preset {
                    preset.name = "\(base) \(number)"
                    number += 1
                }
                if !equalizerPresets.contains(preset) { equalizerPresets.append(preset) }
                added.append(preset)
                DebugLog.log("Equalizer import \(url.lastPathComponent): \(preset.name) \(preset.bands) bass \(preset.bass) treble \(preset.treble), off by \(item.error) dB at most")
            }
        }
        var parts: [String] = []
        if added.count == 1 { parts.append("Imported “\(added[0].name)”.") }
        if added.count > 1 { parts.append("Imported \(added.count) presets.") }
        if furthest >= 0.5 {
            parts.append("\(added.count == 1 ? "It's" : "Some are") made for other bands, so the faders follow \(added.count == 1 ? "it" : "them") to within \(furthest.formatted(.number.precision(.fractionLength(0...1)))) dB.")
        }
        // A few are enough to see what's wrong.
        parts += refused.prefix(2)
        if refused.count > 2 { parts.append(refused.count == 3 ? "1 more wasn't either." : "\(refused.count - 2) more weren't either.") }
        if !unread.isEmpty { parts.append("No equalizer settings in \(unread.joined(separator: ", ")).") }
        return (parts.joined(separator: " "), added.count == 1 ? added[0] : nil)
    }

    /// The output picked in FlacDeck, nil to use the Mac's. The name is kept for when it isn't connected.
    var output: OutputChoice? {
        didSet {
            defaults.set(output?.uid, forKey: Keys.outputUID)
            defaults.set(output?.name, forKey: Keys.outputName)
        }
    }

    /// Settings → Playback: songs about equally loud, from their ReplayGain tags. Off by default.
    var replayGain: ReplayGainMode {
        didSet { defaults.set(replayGain.rawValue, forKey: Keys.replayGain) }
    }

    /// Called when the look changes (appearance, window style, accent), for the widget.
    @ObservationIgnored var onLookChange: (() -> Void)?

    /// The sun/moon button in the toolbar.
    var showThemeButton: Bool {
        didSet { defaults.set(showThemeButton, forKey: Keys.themeButton) }
    }

    /// Grid or list, for the pages where somebody picked one.
    private var layouts: [LayoutPage: PageLayout]

    /// Until somebody picks one it's what looks best: covers, and in Liquid Glass the artists' names.
    func layout(of page: LayoutPage) -> PageLayout {
        layouts[page] ?? (page == .artists && isGlass ? .list : .grid)
    }

    func setLayout(_ layout: PageLayout, of page: LayoutPage) {
        layouts[page] = layout
        defaults.set(layout.rawValue, forKey: page.key)
    }

    var showLyrics: Bool {
        didSet { defaults.set(showLyrics, forKey: Keys.showLyrics) }
    }

    /// Now Playing: what's under the lyrics (Up Next in Liquid Glass, the song's tiles in Studio) is
    /// a slim bar, so the lyrics have the whole height.
    var lyricsHaveRoom: Bool {
        didSet { defaults.set(lyricsHaveRoom, forKey: Keys.lyricsHaveRoom) }
    }

    /// Ask lrclib.net when a song has no lyrics of its own.
    var lyricsOnline: Bool {
        didSet { defaults.set(lyricsOnline, forKey: Keys.lyricsOnline) }
    }

    /// Once a day, let TelemetryDeck count this Mac as a FlacDeck user (UsageCount). Builds
    /// without a TelemetryDeck app ID send nothing either way.
    var shareUsageCount: Bool {
        didSet {
            defaults.set(shareUsageCount, forKey: Keys.shareUsageCount)
            if shareUsageCount {
                UsageCount.sendIfDue()
            }
        }
    }

    @ObservationIgnored private let defaults = AppDefaults.store

    private enum Keys {
        static let appearance = "appearance"
        static let windowStyle = "windowStyle"
        static let glassColor = "glassColor"
        static let accent = "accent"
        static let themeButton = "showThemeButton"
        static let showLyrics = "showLyrics"
        static let lyricsHaveRoom = "lyricsHaveRoom"
        static let lyricsOnline = "lyricsOnline"
        static let watchFolder = "watchFolder"
        static let exclusiveMode = "exclusiveMode"
        static let rateChangeSilence = "rateChangeSilence"
        static let replayGain = "replayGain"
        static let outputUID = "outputUID"
        static let crossfade = "crossfade"
        static let equalizerOn = "equalizerOn"
        static let equalizerBands = "equalizerBands"
        static let equalizerBass = "equalizerBass"
        static let equalizerTreble = "equalizerTreble"
        static let equalizerPresets = "equalizerPresets"
        static let outputName = "outputName"
        static let shareUsageCount = "shareUsageCount"
    }

    init() {
        let stored = AppDefaults.store
        appearance = AppearanceMode(rawValue: stored.string(forKey: Keys.appearance) ?? "") ?? .system
        windowStyle = WindowStyle(saved: stored.string(forKey: Keys.windowStyle)) ?? .glass
        glassColor = GlassColor(rawValue: stored.string(forKey: Keys.glassColor) ?? "") ?? .wallpaper
        accent = AccentStyle(rawValue: stored.string(forKey: Keys.accent) ?? "") ?? .silver
        showThemeButton = stored.object(forKey: Keys.themeButton) as? Bool ?? true
        layouts = LayoutPage.allCases.reduce(into: [:]) { found, page in
            found[page] = PageLayout(rawValue: stored.string(forKey: page.key) ?? "")
        }
        showLyrics = stored.object(forKey: Keys.showLyrics) as? Bool ?? true
        lyricsHaveRoom = stored.bool(forKey: Keys.lyricsHaveRoom)
        lyricsOnline = stored.object(forKey: Keys.lyricsOnline) as? Bool ?? true
        watchFolder = stored.object(forKey: Keys.watchFolder) as? Bool ?? true
        exclusiveMode = stored.object(forKey: Keys.exclusiveMode) as? Bool ?? false
        rateChangeSilence = min(max(stored.object(forKey: Keys.rateChangeSilence) as? Double ?? 0, 0), 2)
        crossfade = min(max(stored.object(forKey: Keys.crossfade) as? Double ?? 0, 0), 12)
        let bands = stored.array(forKey: Keys.equalizerBands) as? [Double] ?? []
        equalizer = EqualizerSettings(
            isOn: stored.bool(forKey: Keys.equalizerOn),
            bands: bands.count == EqualizerSettings.flat.count ? bands.map { min(max($0, -12), 12) } : EqualizerSettings.flat,
            bass: min(max(stored.double(forKey: Keys.equalizerBass), -12), 12),
            treble: min(max(stored.double(forKey: Keys.equalizerTreble), -12), 12))
        equalizerPresets = EqualizerPreset.read(stored.data(forKey: Keys.equalizerPresets))
        output = stored.string(forKey: Keys.outputUID).map { OutputChoice(uid: $0, name: stored.string(forKey: Keys.outputName) ?? $0) }
        replayGain = ReplayGainMode(rawValue: stored.string(forKey: Keys.replayGain) ?? "") ?? .off
        shareUsageCount = stored.object(forKey: Keys.shareUsageCount) as? Bool ?? true
    }

    /// Light or dark for every FlacDeck window, or nil to follow the Mac.
    func applyAppearance() {
        switch appearance {
        case .system:
            NSApplication.shared.appearance = nil
        case .light:
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Whether the windows show dark right now, whatever the setting says.
    var isShowingDark: Bool {
        NSApplication.shared.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// The toolbar's sun/moon button: switch from what's showing now to the other one.
    func toggleLightDark() {
        appearance = isShowingDark ? .light : .dark
    }
}

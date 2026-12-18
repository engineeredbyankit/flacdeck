import Foundation

/// A sound for the equalizer: the ones FlacDeck comes with, popular ones people share online,
/// and your own.
nonisolated struct EqualizerPreset: Identifiable, Sendable, Equatable, Codable {
    var name: String
    var bands: [Double]
    var bass = 0.0
    var treble = 0.0
    /// Where a popular one is from. Shows when the pointer is over it.
    var origin: String?
    var id: String { name }

    static let normal = [
        EqualizerPreset(name: "Flat", bands: EqualizerSettings.flat),
        EqualizerPreset(name: "More Bass", bands: [6, 5, 4, 2, 0, 0, 0, 0, 0, 0]),
        EqualizerPreset(name: "Less Bass", bands: [-6, -5, -4, -2, 0, 0, 0, 0, 0, 0]),
        EqualizerPreset(name: "More Treble", bands: [0, 0, 0, 0, 0, 0, 1.5, 3, 4.5, 5.5]),
        EqualizerPreset(name: "Less Treble", bands: [0, 0, 0, 0, 0, 0, -1.5, -3, -4.5, -5.5]),
        EqualizerPreset(name: "Vocals", bands: [-2, -2, -1, 0, 1.5, 3, 3, 2, 0, -1]),
        EqualizerPreset(name: "Quiet Listening", bands: [6, 4.5, 2.5, 0, -1, -1, 0, 1.5, 3.5, 4.5]),
        EqualizerPreset(name: "Rock", bands: [4, 3, 1.5, 0, -1, -0.5, 1, 2.5, 3, 3]),
        EqualizerPreset(name: "Electronic", bands: [5, 4, 1.5, 0, -1.5, 0, 0.5, 1.5, 3, 4]),
        EqualizerPreset(name: "Classical", bands: [2.5, 2, 1, 0, 0, 0, 0, 1, 2, 2.5]),
    ]

    /// Settings people share and copy from each other. Some of the originals turn every band
    /// up; those are moved down as a whole here, which sounds the same and isn't as quiet.
    static let popular = [
        // 3 6 9 7 6 5 7 9 11 8, less 7 (osxdaily.com/2009/09/30, gigazine.net 2007)
        EqualizerPreset(name: "Perfect", bands: [-4, -1, 2, 0, -1, -2, 0, 2, 4, 1],
                        origin: "The best-known iTunes setting, shared since 2004"),
        // 3 6 9 7 6 5 7 4 11 8, less 6 (gist.github.com/laclefyoshi/8c03d41cf6666bf948d6)
        EqualizerPreset(name: "Eargasm Explosion", bands: [-3, 0, 3, 1, 0, -1, 1, -2, 5, 2],
                        origin: "An internet classic for iTunes"),
        // Read off the sliders in San_X's screenshot, at half strength: the original is harsh
        // (xdaforums.com/t/best-balanced-equalizer-setting-for-poweramp.2674303)
        EqualizerPreset(name: "XDA Balanced", bands: [5, 1.5, -5, 4.5, -0.5, 2.5, 5, -3, 2.5, 6],
                        origin: "San_X’s Poweramp setting from the XDA forum, at half strength"),
        // forum.powerampapp.com/topic/17517, December 2022, to the nearest half dB
        EqualizerPreset(name: "Punchy Vocals", bands: [5, 5, -3, 2.5, 1.5, 5, 3.5, -2.5, 2.5, 0],
                        origin: "Atif’s setting from the Poweramp forum"),
        // Ziyad Nazem's two, from JackHack96/EasyEffects-Presets on GitHub
        EqualizerPreset(name: "Unmasked", bands: [4, 2, 1, 0, -1, -2, 0, 2, 3, 3],
                        origin: "Ziyad Nazem’s “Perfect EQ”, popular on Linux"),
        EqualizerPreset(name: "Boosted", bands: [5, 5, 0, 0, 1, 1, 2, 4, 3, 2],
                        origin: "Ziyad Nazem’s setting with more bass and sparkle"),
        // Both from the comments on osxdaily.com/2009/09/30; the first one less 7
        EqualizerPreset(name: "Big Smile", bands: [-4, -1, 2, 0, -4, -5.5, -2, 2, 4, 1],
                        origin: "CaptainJack’s take on Perfect, with the middle pulled back"),
        EqualizerPreset(name: "Acoustic Stage", bands: [7, 5, 0, -3, 0, 3, -2, 0, 3, 6],
                        origin: "A reader’s setting on OS X Daily for bluegrass and acoustic guitar"),
    ]

    /// Saved ones, from the settings. Anything that doesn't fit is left out.
    static func read(_ data: Data?) -> [EqualizerPreset] {
        guard let data, let saved = try? JSONDecoder().decode([EqualizerPreset].self, from: data) else { return [] }
        let range = EqualizerSettings.range
        return saved.filter { preset in
            preset.bands.count == EqualizerSettings.flat.count && (preset.bands + [preset.bass, preset.treble]).allSatisfy { range.contains($0) }
        }
    }
}

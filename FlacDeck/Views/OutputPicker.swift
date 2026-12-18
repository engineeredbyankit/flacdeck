import SwiftUI

/// The output choices, for a picker: the Mac's output, every output that's connected, and the
/// picked one when it isn't.
struct OutputChoices: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Text(player.macOutputName.isEmpty ? "Same as the Mac" : "Same as the Mac (\(player.macOutputName))")
            .tag(String?.none)
        Divider()
        ForEach(player.outputs) { output in
            Text(output.name).tag(String?.some(output.uid))
        }
        if let picked = settings.output, !player.outputs.contains(where: { $0.uid == picked.uid }) {
            Text("\(picked.name) (not connected)").tag(String?.some(picked.uid))
        }
    }
}

extension Binding where Value == String? {
    /// The picked output's UID, nil for the Mac's output. Setting it moves the music there.
    @MainActor
    static func output(_ settings: AppSettings, _ player: PlayerController) -> Binding<String?> {
        Binding(
            get: { settings.output?.uid },
            set: { uid in
                settings.output = uid.map { uid in
                    player.outputs.first { $0.uid == uid } ?? settings.output.flatMap { $0.uid == uid ? $0 : nil }
                        ?? OutputChoice(uid: uid, name: uid)
                }
                player.setOutput(uid)
            }
        )
    }
}

/// The speaker button in the player bar and on Now Playing: where the music plays.
struct OutputMenu: View {
    var size: CGFloat = 12
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        Menu {
            Picker("Play through", selection: .output(settings, player)) {
                OutputChoices()
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "hifispeaker")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(settings.output == nil ? palette.secondaryText : palette.on)
                .frame(width: 24, height: 26)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help)
        .accessibilityLabel("Output")
    }

    private var help: String {
        guard let picked = settings.output else {
            return "Plays through the Mac's output" + (player.macOutputName.isEmpty ? "" : ", \(player.macOutputName)")
        }
        return player.outputs.contains { $0.uid == picked.uid } ? "Plays through \(picked.name)"
            : "\(picked.name) isn't connected, so FlacDeck uses the Mac's output"
    }
}

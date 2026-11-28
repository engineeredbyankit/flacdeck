import SwiftUI

/// FlacDeck → Settings (⌘,), also the gear at the bottom of the sidebar.
/// Its own tab strip instead of a TabView: the system's tab toolbar always uses the fixed
/// accent color, and this one follows the song's color and the window style like the rest.
struct SettingsView: View {
    @State private var page = SettingsPage.general

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(SettingsPage.allCases) { item in
                    SettingsPageButton(page: item, isSelected: page == item) {
                        page = item
                    }
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 2)
            switch page {
            case .general: GeneralSettings()
            case .lyrics: LyricsSettings()
            case .library: LibrarySettings()
            }
        }
        .frame(width: 560)
        .navigationTitle(page.title)
        .songTint()
        .windowBackground()
    }
}

private enum SettingsPage: String, CaseIterable, Identifiable {
    case general
    case lyrics
    case library

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .lyrics: "Lyrics"
        case .library: "Library"
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .lyrics: "quote.bubble"
        case .library: "folder"
        }
    }
}

private struct SettingsPageButton: View {
    let page: SettingsPage
    let isSelected: Bool
    let action: () -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: page.symbol)
                    .font(.system(size: 17))
                    .frame(height: 22)
                Text(page.title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
            }
            .frame(width: 66, height: 48)
            .foregroundStyle(isSelected ? palette.text : palette.secondaryText)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(palette.selection)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A setting: its name on the left, the choice and a line about it on the right.
private struct SettingRow<Control: View>: View {
    let title: String
    var help = ""
    @ViewBuilder var control: () -> Control
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.text)
                .frame(width: 118, alignment: .trailing)
            VStack(alignment: .leading, spacing: 6) {
                control()
                if !help.isEmpty {
                    Text(help)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct GeneralSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(Updates.self) private var updates
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        @Bindable var settings = settings
        @Bindable var updates = updates
        let palette = Palette(scheme, glass: settings.isGlass)
        VStack(alignment: .leading, spacing: 20) {
            SettingRow(title: "Appearance", help: "Dark is pure black. Light is silver, like the icon.") {
                SegmentedChoice(selection: $settings.appearance, options: AppearanceMode.allCases.map {
                    ChoiceOption(value: $0, title: $0.title)
                }, metal: true)
            }
            if AppSettings.glassAvailable {
                SettingRow(title: "Window style", help: "Liquid Glass lets the desktop show through the window, in light and dark mode. Standard is solid.") {
                    SegmentedChoice(selection: $settings.windowStyle, options: WindowStyle.allCases.map {
                        ChoiceOption(value: $0, title: $0.title)
                    }, metal: true)
                }
            }
            SettingRow(title: "Accent", help: "Silver matches the FlacDeck icon. From the cover takes the playing song’s colors.") {
                SegmentedChoice(selection: $settings.accent, options: AccentStyle.allCases.map {
                    ChoiceOption(value: $0, title: $0.title)
                }, metal: true)
            }
            SettingRow(title: "Folders", help: "How the Folders page shows your folders.") {
                SegmentedChoice(selection: $settings.folderLayout, options: [
                    ChoiceOption(value: FolderLayout.grid, title: "Grid"),
                    ChoiceOption(value: FolderLayout.list, title: "List"),
                ], metal: true)
            }
            Rectangle()
                .fill(palette.line)
                .frame(height: 1)
            SettingRow(title: "Toolbar") {
                Toggle("Show the light and dark button", isOn: $settings.showThemeButton)
                    .toggleStyle(.checkbox)
            }
            SettingRow(title: "Mini player", help: "Opens it from anywhere in the app. It floats above other windows and shows on every desktop.") {
                Text("⌥⌘M")
                    .font(.system(size: 12, weight: .semibold))
                    .monospaced()
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(palette.chipBorder, lineWidth: 1))
            }
            SettingRow(title: "Updates", help: "Once a day FlacDeck looks at its GitHub page for a new version, and asks before it installs one.") {
                HStack(spacing: 12) {
                    Toggle("Check for updates automatically", isOn: $updates.checksAutomatically)
                        .toggleStyle(.checkbox)
                    Button("Check Now") {
                        updates.checkNow()
                    }
                    .disabled(!updates.canCheck)
                }
            }
            if UsageCount.isAvailable {
                SettingRow(title: "Usage count", help: "Once a day FlacDeck tells TelemetryDeck it was used, so I can see how many people use it. It sends a random ID made on this Mac and the app version, nothing about your music.") {
                    Toggle("Count me as a FlacDeck user", isOn: $settings.shareUsageCount)
                        .toggleStyle(.checkbox)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 18)
        .padding(.bottom, 24)
    }
}

private struct LyricsSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LyricsStore.self) private var lyrics
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @State private var showingMissing = false
    @State private var confirmingDelete = false

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                Toggle("Show lyrics on Now Playing", isOn: $settings.showLyrics)
                Toggle("Look for lyrics online (lrclib.net)", isOn: $settings.lyricsOnline)
            } footer: {
                Text("FlacDeck uses lyrics in this order: ones you added, an .lrc file next to the song, the song's own tags, then lrclib.net, a free lyrics site. Lyrics it finds are saved, so they work offline.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    if lyrics.batchRunning {
                        ProgressView(value: Double(lyrics.batchDone), total: Double(max(lyrics.batchTotal, 1)))
                            .frame(width: 160)
                        Button("Stop") {
                            lyrics.cancelDownload()
                        }
                    } else {
                        Button("Download Lyrics for All Songs") {
                            lyrics.downloadAll(library.tracks)
                        }
                        .disabled(library.tracks.isEmpty)
                        Button("Delete Saved Lyrics…") {
                            confirmingDelete = true
                        }
                    }
                    Spacer()
                }
                if !lyrics.batchNote.isEmpty {
                    Text(lyrics.batchNote)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if !lyrics.batchRunning && !lyrics.missingTracks.isEmpty {
                    Button(showingMissing ? "Hide Songs Without Lyrics" : "Show Songs Without Lyrics") {
                        showingMissing.toggle()
                    }
                    if showingMissing {
                        ForEach(lyrics.missingTracks.prefix(12)) { track in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(track.title)
                                        .lineLimit(1)
                                    Text(track.displayArtist)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button("Play") {
                                    player.play([track], startAt: 0, shuffled: false, context: nil)
                                    ui.showNowPlaying = true
                                }
                                .help("Play it, then add lyrics on Now Playing with Paste Lyrics")
                            }
                        }
                        if lyrics.missingTracks.count > 12 {
                            Text("and \(lyrics.missingTracks.count - 12) more")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text("Fetches lyrics for every song now, so they're ready offline. Songs that already have lyrics are skipped; songs that had none are looked up again, more widely: other spellings of the title, any of the singers, and other versions of the song (those show without times).")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Delete all saved lyrics?", isPresented: $confirmingDelete) {
            Button("Delete Saved Lyrics", role: .destructive) {
                lyrics.deleteAllSaved()
                lyrics.show(player.currentTrack)
            }
        } message: {
            Text("Lyrics FlacDeck downloaded and lyrics you pasted are deleted. Lyrics inside your song files and .lrc files next to them stay. Download Lyrics for All Songs gets them back.")
        }
    }
}

private struct LibrarySettings: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(ListeningHistory.self) private var history
    @Environment(AppSettings.self) private var settings
    @State private var confirmingClear = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Folder") {
                    Text(library.rootURL?.path(percentEncoded: false) ?? "None chosen")
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                LabeledContent("Songs") {
                    Text("\(library.tracks.count)")
                        .monospacedDigit()
                }
                HStack {
                    Button("Change Folder…") {
                        library.chooseFolder()
                    }
                    Button("Rescan Now") {
                        library.rescan(reason: "settings")
                    }
                    .disabled(library.rootURL == nil || library.isScanning)
                    if library.isScanning {
                        ProgressView().controlSize(.small)
                    }
                }
                Toggle("Watch the folder for changes", isOn: watching)
                if let checked = library.lastScanAt {
                    LabeledContent("Last checked") {
                        Text("\(checked.formatted(date: .omitted, time: .shortened)), \(library.lastScanNote)")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Music folder")
            } footer: {
                Text(library.isWatching
                     ? "FlacDeck is watching this folder: songs you add, move, rename or delete show up on their own within a few seconds, in any folder inside it. Rescan Now is only needed if something looks off."
                     : "FlacDeck isn't watching the folder. Press Rescan Now after you add or remove songs, or turn watching on.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Sound") {
                LabeledContent("Output") {
                    Text(player.outputName.isEmpty ? "Follows your Mac's output" : player.outputName)
                        .foregroundStyle(.secondary)
                }
                Text("FlacDeck plays through whatever output your Mac uses and switches it to each song's sample rate, so nothing is resampled when the output supports that rate. FlacDeck's volume bar is your Mac's volume, so it moves with the volume keys, and FlacDeck sends the music untouched. On outputs whose volume macOS can't set, like some USB DACs, the bar is FlacDeck's own volume: at 100% the music plays untouched, below that FlacDeck turns it down.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section("Listening history") {
                LabeledContent("Plays saved") {
                    Text("\(history.summary.totalPlays)")
                        .monospacedDigit()
                }
                Button("Clear Listening History…") {
                    confirmingClear = true
                }
                .disabled(history.summary.totalPlays == 0 && history.summary.recent.isEmpty)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .confirmationDialog("Clear your listening history?", isPresented: $confirmingClear) {
            Button("Clear History", role: .destructive) {
                history.clear()
            }
        } message: {
            Text("Home's recently played, most played and this week's listening start again from zero. Your songs and playlists stay.")
        }
    }

    private var watching: Binding<Bool> {
        Binding(
            get: { settings.watchFolder },
            set: { enabled in
                settings.watchFolder = enabled
                library.setWatching(enabled)
            }
        )
    }
}

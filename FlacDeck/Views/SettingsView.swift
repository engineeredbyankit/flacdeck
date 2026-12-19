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
            case .appearance: AppearanceSettings()
            case .lyrics: LyricsSettings()
            case .library: LibrarySettings()
            case .playback: PlaybackSettings()
            case .sound: SoundSettings()
            case .equalizer: EqualizerView()
            }
        }
        .frame(width: 560)
        .navigationTitle(page.title)
        .quietTint()
        .windowBackground()
    }
}

private enum SettingsPage: String, CaseIterable, Identifiable {
    case general
    case appearance
    case lyrics
    case library
    case playback
    case sound
    case equalizer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .lyrics: "Lyrics"
        case .library: "Library"
        case .playback: "Playback"
        case .sound: "Sound"
        case .equalizer: "Equalizer"
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .appearance: "circle.lefthalf.filled"
        case .lyrics: "quote.bubble"
        case .library: "folder"
        case .playback: "play.circle"
        case .sound: "hifispeaker"
        case .equalizer: "slider.vertical.3"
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
            .frame(width: 70, height: 48)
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

/// A keyboard shortcut, each key on its own cap.
private struct KeyCaps: View {
    let keys: [String]
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .frame(width: 24, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.field))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Option Command M")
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
    @State private var isDefaultPlayer = DefaultPlayer.isDefault
    @State private var defaultPlayerNote: String?

    var body: some View {
        @Bindable var settings = settings
        @Bindable var updates = updates
        VStack(alignment: .leading, spacing: 20) {
            SettingRow(title: "Mini player", help: "Opens it from anywhere in the app. It floats above other windows and shows on every desktop.") {
                KeyCaps(keys: ["⌥", "⌘", "M"])
            }
            SettingRow(title: "Music files", help: defaultPlayerNote ?? "Finder then opens FLAC, MP3, M4A, WAV and every other kind of file FlacDeck plays with it when you double-click them. To change it back, pick a file in Finder, choose Get Info, and set Open with.") {
                Button(isDefaultPlayer ? "FlacDeck Is the Default Player" : "Make FlacDeck the Default Player") {
                    Task {
                        let refused = await DefaultPlayer.makeDefault()
                        isDefaultPlayer = DefaultPlayer.isDefault
                        defaultPlayerNote = refused == 0 ? nil : "macOS didn't change \(refused) of the \(DefaultPlayer.types.count) file types. You can set them in Finder: pick a file, choose Get Info, and set Open with."
                    }
                }
                .disabled(isDefaultPlayer)
            }
            SettingRow(title: "Updates", help: "Once a day FlacDeck looks at its GitHub page for a new version, and asks before it installs one.") {
                HStack(spacing: 12) {
                    Toggle("Check for updates automatically", isOn: $updates.checksAutomatically)
                        .toggleStyle(.checkbox)
                        .switchTint()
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
                        .switchTint()
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 18)
        .padding(.bottom, 24)
    }
}

/// How FlacDeck looks: dark or light, which of the three looks, and where its colors come from.
private struct AppearanceSettings: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ThemeModel.self) private var theme

    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 20) {
            SettingRow(title: "Appearance", help: "Every look has a dark and a light version.") {
                SegmentedChoice(selection: $settings.appearance, options: AppearanceMode.allCases.map {
                    ChoiceOption(value: $0, title: $0.title)
                }, metal: true)
            }
            SettingRow(title: "Look", help: AppSettings.glassAvailable
                ? "Liquid Glass lets your desktop shine through. Gallery has the player on the left, Studio on the right, and both are solid."
                : "Gallery has the player on the left, Studio on the right. Liquid Glass needs macOS 26.") {
                PreviewChoice(name: "Look", selection: Binding(get: { settings.look }, set: { settings.windowStyle = $0 }),
                              options: WindowStyle.available.map { .init(value: $0, title: $0.title) }, width: 107) { look in
                    LookPreview(look: look)
                }
            }
            if settings.isGlass {
                SettingRow(title: "Glass color") {
                    PreviewChoice(name: "Glass color", selection: $settings.glassColor, options: GlassColor.allCases.map {
                        .init(value: $0, title: $0.title, detail: $0 == .wallpaper ? "Calm, and always the same" : "Changes with every cover")
                    }, width: 166) { color in
                        if color == .wallpaper {
                            GlassPreview(left: Color(hex: 0x4E86BC), right: Color(hex: 0x8458B8))
                        } else {
                            // The playing song's own color, when there is one.
                            let song = theme.coverColor(for: .dark) ?? Color(hex: 0x3D50F0)
                            GlassPreview(left: song, right: song.mix(with: Color(hex: 0xC8703A), amount: 0.6), tint: song)
                        }
                    }
                }
            }
            SettingRow(title: "Accent", help: "Silver stays the same. From the cover takes the playing song’s colors.") {
                SegmentedChoice(selection: $settings.accent, options: AccentStyle.allCases.map {
                    ChoiceOption(value: $0, title: $0.title)
                }, metal: true)
            }
            SettingRow(title: "Folders", help: "How the Folders page shows your folders. \(settings.isGlass ? "Albums and Artists" : "Albums, Artists and Playlists") have the same choice at the top of the page.") {
                SegmentedChoice(selection: Binding(get: { settings.layout(of: .folders) }, set: { settings.setLayout($0, of: .folders) }), options: [
                    ChoiceOption(value: PageLayout.grid, title: "Grid"),
                    ChoiceOption(value: PageLayout.list, title: "List"),
                ], metal: true)
            }
            SettingRow(title: "Toolbar") {
                Toggle("Show the light and dark button", isOn: $settings.showThemeButton)
                    .toggleStyle(.checkbox)
                    .switchTint()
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
                    .switchTint()
                Toggle("Look for lyrics online (lrclib.net)", isOn: $settings.lyricsOnline)
                    .switchTint()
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
    @Environment(ListeningHistory.self) private var history
    @Environment(AppSettings.self) private var settings
    @State private var confirmingClear = false
    @State private var removing: MusicFolder?

    var body: some View {
        Form {
            Section {
                if library.musicFolders.count > 5 {
                    // Many folders scroll in place, so the window still fits on the screen.
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(library.musicFolders) { folder in
                                MusicFolderRow(folder: folder) {
                                    removing = folder
                                }
                                if folder.id != library.musicFolders.last?.id {
                                    Divider()
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .frame(height: 290)
                } else {
                    ForEach(library.musicFolders) { folder in
                        MusicFolderRow(folder: folder) {
                            removing = folder
                        }
                    }
                }
                if library.musicFolders.isEmpty {
                    Text("No music folder yet")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Add Folder…") {
                        library.chooseFolders()
                    }
                    Button("Rescan Now") {
                        library.rescan(reason: "settings")
                    }
                    .disabled(library.musicFolders.isEmpty || library.isScanning)
                    if library.isScanning {
                        ProgressView().controlSize(.small)
                        Text(library.statusText)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Toggle("Watch the folders for changes", isOn: watching)
                    .switchTint()
                if let checked = library.lastScanAt {
                    LabeledContent("Last checked") {
                        Text("\(checked.formatted(date: .omitted, time: .shortened)), \(library.lastScanNote)")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Music folders")
            } footer: {
                Text(footer)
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
        .confirmationDialog("Remove “\(removing?.name ?? "")” from FlacDeck?", isPresented: removingBinding, presenting: removing) { folder in
            Button("Remove Folder", role: .destructive) {
                library.removeFolder(folder.path)
            }
        } message: { folder in
            Text((folder.songCount == 1 ? "Its song leaves" : "Its \(folder.songCount.formatted()) songs leave")
                 + " your library. The files stay where they are, and playlists keep their place, so adding the folder back brings them back.")
        }
    }

    private var footer: String {
        if library.musicFolders.isEmpty {
            return "Add the folder with your music. You can add more than one, from other drives too."
        }
        let watched = library.isWatching
            ? "FlacDeck watches these folders: songs you add, move, rename or delete show up on their own within a few seconds."
            : "FlacDeck isn't watching the folders. Press Rescan Now after you add or remove songs, or turn watching on."
        return watched + " A folder on a drive that isn't connected keeps its songs, hidden, and they come back when you connect the drive."
    }

    private var removingBinding: Binding<Bool> {
        Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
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

/// The output: sample rate, bit depth, volume, and exclusive mode.
private struct SoundSettings: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Form {
            Section {
                Picker("Output", selection: .output(settings, player)) {
                    OutputChoices()
                }
                Text("FlacDeck plays through whatever output your Mac uses, or only through the one you pick here or with the speaker button next to the volume: your DAC for the music, the Mac's speakers for everything else. While the one you picked isn't connected, FlacDeck uses the Mac's output. It switches the output to each song's sample rate and to the most bits it has (24 or 32), so nothing is resampled or cut down when the output supports the song's rate, and puts both back when you quit. The volume bar is the output's own volume in macOS (for the Mac's output, the one the volume keys change), and FlacDeck sends the music untouched. On outputs whose volume macOS can't set, like some USB DACs, the bar is FlacDeck's own volume: at 100% the music plays untouched, below that FlacDeck turns it down.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                Picker("Silence after a rate change", selection: silence) {
                    ForEach(AppSettings.rateChangeSilenceChoices, id: \.self) { seconds in
                        Text(secondsLabel(seconds)).tag(seconds)
                    }
                }
                Text("Some DACs need a moment to switch to a new sample rate, and cut the first notes of a song or pop. FlacDeck can play a little silence first, only when the rate changes.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Exclusive mode", isOn: exclusive)
                    .switchTint()
                Text("While a song plays, FlacDeck has the output to itself: macOS moves other apps and alert sounds to another output, like your Mac's speakers, so they don't mix into the music. The volume keys go with them, so use FlacDeck's volume bar. When you pause, everything goes back. An app where you picked this output by hand can still play through it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var exclusive: Binding<Bool> {
        Binding(
            get: { settings.exclusiveMode },
            set: { enabled in
                settings.exclusiveMode = enabled
                player.setExclusiveMode(enabled)
            }
        )
    }


    private var silence: Binding<Double> {
        Binding(
            get: { settings.rateChangeSilence },
            set: { seconds in
                settings.rateChangeSilence = seconds
                player.setRateChangeSilence(seconds)
            }
        )
    }

}

private func secondsLabel(_ seconds: Double) -> String {
    seconds == 0 ? "Off" : "\(seconds.formatted()) s"
}

/// Settings → Playback: what FlacDeck does between songs, and how loud each one plays.
private struct PlaybackSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Form {
            Section {
                Picker("Crossfade", selection: crossfade) {
                    ForEach(AppSettings.crossfadeChoices, id: \.self) { seconds in
                        Text(secondsLabel(seconds)).tag(seconds)
                    }
                }
                Text("The end of a song fades into the start of the next. Songs that follow each other on an album still play as they were made, without a fade, and so do songs at different sample rates. Only the fade itself isn't bit-perfect.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("ReplayGain") {
                    SegmentedChoice(selection: replayGain, options: ReplayGainMode.allCases.map {
                        ChoiceOption(value: $0, title: $0.title)
                    }, metal: true)
                }
                Text("Plays songs about equally loud, using the ReplayGain tags in their files. Track evens out every song, Album keeps the quiet and loud songs of an album as they are. Songs without the tags play as they are, and no song is turned up so far that it clips. While it's on, songs with the tags aren't bit-perfect.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Section {
                LabeledContent("Songs without the tags") {
                    HStack(spacing: 10) {
                        if !scanStatus.isEmpty {
                            Text(scanStatus)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        if app.gainScan.isRunning {
                            Button("Stop") { app.gainScan.stop() }
                        } else {
                            Button("Scan") { app.gainScan.start(library: app.library) }
                        }
                    }
                }
                Text("FlacDeck can measure how loud the songs without ReplayGain tags are, so ReplayGain works for them too. The result stays in FlacDeck's library, your files aren't changed. Songs measured before are skipped, so scan again after adding music.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var scanStatus: String {
        switch app.gainScan.state {
        case .idle: ""
        case .looking: "Looking through your songs…"
        case .measuring(let done, let total): "\(done.formatted()) of \(total.formatted())"
        case .finished(let measured, let unreadable):
            (measured == 0 ? "No new songs to measure" : "\(measured.formatted()) \(measured == 1 ? "song" : "songs") measured")
                + (unreadable > 0 ? ", \(unreadable.formatted()) unreadable" : "")
        }
    }

    private var crossfade: Binding<Double> {
        Binding(
            get: { settings.crossfade },
            set: { seconds in
                settings.crossfade = seconds
                player.setCrossfade(seconds)
            }
        )
    }
    private var replayGain: Binding<ReplayGainMode> {
        Binding(
            get: { settings.replayGain },
            set: { mode in
                settings.replayGain = mode
                player.setReplayGain(mode)
            }
        )
    }
}

/// One music folder in Settings: its name, where it is, how many songs, and whether it's there.
private struct MusicFolderRow: View {
    let folder: MusicFolder
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: folder.path.hasPrefix("/Volumes/") ? "externaldrive" : "folder")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                    .lineLimit(1)
                Text(folder.path)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                if let problem {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(Self.songs(folder.songCount))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button(action: remove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("Remove this folder from FlacDeck")
        }
        .opacity(folder.isAvailable ? 1 : 0.75)
    }

    private var problem: String? {
        switch folder.state {
        case .notConnected:
            "Not connected. Its songs are hidden until it's back."
        case .noAccess:
            "macOS isn't letting FlacDeck read it. Turn on FlacDeck's access in System Settings → Privacy & Security → Files & Folders."
        case .checking, .connected:
            nil
        }
    }

    static func songs(_ count: Int) -> String {
        count == 1 ? "1 song" : "\(count.formatted()) songs"
    }
}

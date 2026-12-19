import SwiftUI

/// Whether the sidebar shows and how wide it is. Kept between launches.
@Observable
final class GlassSidebarState {
    static let shared = GlassSidebarState()
    static let widths: ClosedRange<CGFloat> = 200...300

    var isShown: Bool {
        didSet { AppDefaults.store.set(!isShown, forKey: "glassSidebarHidden") }
    }

    var width: CGFloat {
        didSet { AppDefaults.store.set(Double(width), forKey: "glassSidebarWidth") }
    }

    private init() {
        isShown = !AppDefaults.store.bool(forKey: "glassSidebarHidden")
        let saved = AppDefaults.store.double(forKey: "glassSidebarWidth")
        width = saved > 0 ? min(max(saved, Self.widths.lowerBound), Self.widths.upperBound) : 220
    }

    func toggle() {
        withAnimation(.smooth(duration: 0.28)) {
            isShown.toggle()
        }
    }
}

/// Shows or hides the sidebar, next to the window's own buttons.
struct GlassSidebarButton: View {
    var body: some View {
        let sidebar = GlassSidebarState.shared
        Button {
            sidebar.toggle()
        } label: {
            Label(sidebar.isShown ? "Hide Sidebar" : "Show Sidebar", systemImage: "sidebar.leading")
        }
        .help(sidebar.isShown ? "Hide the sidebar (⌃⌘S)" : "Show the sidebar (⌃⌘S)")
    }
}

/// The sections, the playlists and Settings on one floating sheet of glass. macOS draws its own
/// sidebar flush with the window's edge, and names scrolled through behind its bottom row. Here the
/// list ends above Settings, and names fade out before it.
struct GlassSidebar: View {
    /// The title bar's height, which the sheet reaches into (the window's buttons are on it).
    let topSpace: CGFloat
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(PlaylistModel.self) private var playlists
    @Environment(ThemeModel.self) private var theme
    @Environment(SleepTimer.self) private var sleepTimer
    @Environment(\.colorScheme) private var scheme
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    /// Letters typed in the list jump to the name that starts with them.
    @State private var typed = ""
    @State private var typedAt = Date.distantPast

    private static let sections: [(title: String, symbol: String, item: SidebarItem)] = [
        ("Home", "house", .home),
        ("Now Playing", "waveform", .nowPlaying),
        ("Folders", "folder", .folders),
        ("Albums", "square.stack", .albums),
        ("Artists", "music.mic", .artists),
        ("All Songs", "music.note", .allSongs),
        ("Favorites", "heart", .favorites),
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            list
            footer
        }
        .padding(.top, topSpace - 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .glassSurface(cornerRadius: 18)
        .onChange(of: ui.searchFocusRequest) {
            // ⌘F with the sidebar hidden brings it back, for the search field on it.
            if GlassSidebarState.shared.isShown {
                searchFocused = true
            }
        }
        .onAppear {
            listFocused = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }

    private var palette: Palette {
        Palette(scheme, glass: true)
    }

    /// The icon and name, then the search field.
    private var header: some View {
        @Bindable var ui = ui
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                BrandLogo(size: 28)
                Text("FlacDeck")
                    .font(.system(size: 16, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(palette.text)
            }
            .padding(.horizontal, 6)
            SearchBox(text: $ui.searchText, focused: $searchFocused)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 4)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    heading("Library")
                        .padding(.top, 8)
                    ForEach(Self.sections, id: \.item) { section in
                        GlassSidebarRow(title: section.title, symbol: section.symbol, item: section.item,
                                        iconColor: iconColor, isFocused: listFocused, select: select)
                    }
                    HStack(spacing: 0) {
                        heading("Playlists")
                        Spacer(minLength: 4)
                        Button {
                            ui.newPlaylistRequest += 1
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 26, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("New Playlist (⌘N)")
                        .accessibilityLabel("New Playlist")
                        .padding(.trailing, 2)
                    }
                    .padding(.top, 14)
                    ForEach(playlists.playlists) { playlist in
                        GlassSidebarRow(title: playlist.name, symbol: "music.note.list", item: .playlist(playlist.id),
                                        context: .playlist(playlist.id),
                                        iconColor: iconColor, isFocused: listFocused, select: select)
                            .contextMenu {
                                PlaylistMenu(id: playlist.id)
                            }
                    }
                }
                .padding(.horizontal, 8)
            }
            // The fade's height, so the last playlist scrolls clear of it.
            .safeAreaPadding(.bottom, Self.fade)
            .scrollIndicators(.never)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 12)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fade)
                }
            }
            .focusable()
            .focused($listFocused)
            .focusEffectDisabled()
            .onKeyPress(.upArrow) { move(-1, proxy) }
            .onKeyPress(.downArrow) { move(1, proxy) }
            .onKeyPress(characters: .alphanumerics, phases: .down) { press in
                press.modifiers.isDisjoint(with: [.command, .control, .option]) ? jump(press.characters, proxy) : .ignored
            }
            .onChange(of: ui.sidebar) {
                if let item = ui.sidebar {
                    proxy.scrollTo(item)
                }
            }
        }
    }

    private static let fade: CGFloat = 30

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(palette.secondaryText)
            .padding(.leading, 8)
            .frame(height: 22)
            .accessibilityAddTraits(.isHeader)
    }

    /// Grey, or the song's color with the From the cover accent.
    private var iconColor: Color {
        settings.usesCoverColors ? theme.accent(for: scheme, settings: settings) : palette.icon
    }

    /// The scan and the sleep timer while there's something to say, then Settings in its own bar,
    /// which ends level with the player bar.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !library.statusText.isEmpty {
                HStack(spacing: 7) {
                    if library.isScanning {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 18)
                    }
                    Text(library.statusText)
                        .lineLimit(3)
                        .help(library.statusText)
                }
                .padding(.horizontal, 8)
            }
            if let summary = sleepTimer.summary {
                HStack(spacing: 7) {
                    Image(systemName: "moon.zzz")
                        .frame(width: 18)
                    Text(summary)
                        .monospacedDigit()
                }
                .padding(.horizontal, 8)
                .help("Sleep timer. Turn it off in the toolbar or the Playback menu.")
                .accessibilityElement(children: .combine)
            }
            GlassSettingsBar()
                .padding(.top, 2)
        }
        .font(.system(size: 11))
        .foregroundStyle(palette.secondaryText)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func select(_ item: SidebarItem) {
        listFocused = true
        // The section that's open, clicked while search results are in its place: back to it.
        if ui.sidebar == item {
            ui.searchText = ""
        } else {
            ui.sidebar = item
        }
    }

    private var items: [(title: String, item: SidebarItem)] {
        Self.sections.map { ($0.title, $0.item) } + playlists.playlists.map { ($0.name, .playlist($0.id)) }
    }

    private func move(_ step: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let items = items
        let index = items.firstIndex { $0.item == ui.sidebar }.map { $0 + step } ?? 0
        if items.indices.contains(index) {
            ui.sidebar = items[index].item
        }
        return .handled
    }

    private func jump(_ characters: String, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let now = Date()
        typed = now.timeIntervalSince(typedAt) < 1 ? typed + characters : characters
        typedAt = now
        if let match = items.first(where: { $0.title.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }) {
            ui.sidebar = match.item
        }
        return .handled
    }
}

private struct GlassSidebarRow: View {
    let title: String
    let symbol: String
    let item: SidebarItem
    /// The playlist's mark shows while the music plays from it.
    var context: PlayContext?
    let iconColor: Color
    /// The keyboard is in the list: the selected row is a little brighter.
    let isFocused: Bool
    let select: (SidebarItem) -> Void
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let isOn = ui.sidebar == item
        let palette = Palette(scheme, glass: true)
        Button {
            select(item)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(iconColor)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 13, weight: isOn ? .semibold : .medium))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let context {
                    PlayingMark(context: context)
                }
            }
            .padding(.leading, 7)
            .padding(.trailing, 9)
            .frame(height: 31)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(fill(isOn: isOn))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .id(item)
    }

    private func fill(isOn: Bool) -> Color {
        let base: Color = scheme == .dark ? .white : .black
        if isOn {
            return base.opacity((scheme == .dark ? 0.17 : 0.09) + (isFocused ? 0.04 : 0))
        }
        return hovering ? base.opacity(scheme == .dark ? 0.07 : 0.04) : .clear
    }
}

/// Settings at the bottom of the sidebar: a raised bar. It isn't Liquid Glass of its own, since
/// glass on the sidebar's glass turns muddy.
private struct GlassSettingsBar: View {
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let palette = Palette(scheme, glass: true)
        let isDark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        SettingsLink {
            HStack(spacing: 8) {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(palette.icon)
                    .frame(width: 20)
                Text("Settings")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: 40)
            .background {
                shape.fill(LinearGradient(colors: isDark ? [.white.opacity(0.19), .white.opacity(0.11)] : [.black.opacity(0.035), .black.opacity(0.065)],
                                          startPoint: .top, endPoint: .bottom))
                shape.fill(.white.opacity(hovering ? (isDark ? 0.06 : 0.3) : 0))
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: isDark ? [.white.opacity(0.36), .white.opacity(0.10)] : [.black.opacity(0.06), .black.opacity(0.12)],
                                                  startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("FlacDeck settings (⌘,)")
    }
}

/// View → Toggle Sidebar, which macOS adds on its own and sends to whoever takes it.
extension AppDelegate: NSMenuItemValidation {
    @objc func toggleSidebar(_ sender: Any?) {
        GlassSidebarState.shared.toggle()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(toggleSidebar(_:)) || AppSettings.shared.isGlass
    }
}

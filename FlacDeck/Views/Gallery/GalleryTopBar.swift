import SwiftUI

/// The top of the Gallery look: the logo, the sections as tabs, search, the window's buttons
/// and Settings. The empty parts move the window.
struct GalleryTopBar: View {
    let width: CGFloat
    @Environment(UIState.self) private var ui
    @Environment(\.colorScheme) private var scheme
    @State private var searchOpen = false
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedTab: SidebarItem?

    private static let tabs: [(title: String, item: SidebarItem, shortcut: String)] = [
        ("Home", .home, "⌘0"), ("Playlists", .playlists, ""), ("Folders", .folders, "⌘1"), ("Albums", .albums, "⌘3"),
        ("Artists", .artists, "⌘4"), ("All Songs", .allSongs, "⌘2"), ("Favorites", .favorites, "⌘5"),
    ]

    /// With room for it the search field always shows; else it's a button that opens the field
    /// in the place of the buttons next to it. The tabs stay whole either way.
    private var showsField: Bool { width >= 860 }
    private var tabGap: CGFloat { width >= 860 ? 20 : (width >= 760 ? 18 : (width >= 690 ? 13 : 9)) }
    private var tabSize: CGFloat { width >= 760 ? 14 : 13 }

    var body: some View {
        HStack(spacing: 0) {
            BrandLogo(size: width >= 760 ? 28 : 24)
                .padding(.trailing, width >= 760 ? 20 : (width >= 690 ? 13 : 10))
                .allowsHitTesting(false)
            tabRow
            Spacer(minLength: width >= 860 ? 18 : 10)
            HStack(spacing: 4) {
                if showsField {
                    searchField
                        .frame(minWidth: 120, maxWidth: 220)
                        .padding(.trailing, 4)
                    buttons
                } else if searchOpen || ui.isSearching {
                    searchField
                        .frame(width: 124)
                } else {
                    Button {
                        openSearch()
                    } label: {
                        Label("Search", systemImage: "magnifyingglass")
                    }
                    .help("Search titles, artists, albums and folders (⌘F)")
                    buttons
                }
                SettingsLink {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("FlacDeck settings (⌘,)")
            }
            .buttonStyle(GalleryIconStyle())
        }
        .padding(.leading, PageStyle.gallery.side)
        .padding(.trailing, PageStyle.gallery.side - 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowDragArea())
        .onChange(of: ui.searchFocusRequest) {
            openSearch()
        }
        .startsWithoutCursor($searchFocused)
        .onChange(of: ui.sidebar) {
            closeSearch()
        }
        .onChange(of: searchFocused) {
            // Left with nothing typed: back to the button.
            if !searchFocused, !ui.isSearching {
                searchOpen = false
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: 2) {
            MainToolbarButtons()
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var searchField: some View {
        @Bindable var ui = ui
        return SearchBox(text: $ui.searchText, focused: $searchFocused)
            // The first Esc clears the text (SearchBox), the next one leaves the field.
            .onKeyPress(.escape) {
                guard ui.searchText.isEmpty else { return .ignored }
                closeSearch()
                return .handled
            }
    }

    private func closeSearch() {
        searchFocused = false
        searchOpen = false
    }

    private func openSearch() {
        searchOpen = true
        // The field has to be there before it can take the keyboard.
        DispatchQueue.main.async {
            searchFocused = true
        }
    }

    private var tabRow: some View {
        HStack(spacing: tabGap) {
            ForEach(Self.tabs, id: \.item) { tab in
                GalleryTab(title: tab.title, size: tabSize, isOn: isOn(tab.item)) {
                    open(tab.item)
                }
                .focused($focusedTab, equals: tab.item)
                .help(tab.shortcut.isEmpty ? tab.title : "\(tab.title) (\(tab.shortcut))")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .onKeyPress(.leftArrow) { move(by: -1) }
        .onKeyPress(.rightArrow) { move(by: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    /// An open playlist is in Playlists. Search results and Now Playing are in no section.
    private func isOn(_ item: SidebarItem) -> Bool {
        guard !ui.showsSearchResults else { return false }
        if item == .playlists, case .playlist = ui.sidebar { return true }
        return (ui.sidebar ?? .home) == item
    }

    /// The tab that's on goes back to the top of its section.
    private func open(_ item: SidebarItem) {
        ui.searchText = ""
        closeSearch()
        if ui.sidebar == item {
            ui.closePages()
        } else {
            ui.sidebar = item
        }
    }

    /// The arrow keys, while a tab has the keyboard focus (Full Keyboard Access).
    private func move(by step: Int) -> KeyPress.Result {
        guard let focusedTab, let index = Self.tabs.firstIndex(where: { $0.item == focusedTab }),
              Self.tabs.indices.contains(index + step) else { return .ignored }
        let next = Self.tabs[index + step].item
        self.focusedTab = next
        open(next)
        return .handled
    }
}

private struct GalleryTab: View {
    let title: String
    let size: CGFloat
    let isOn: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let palette = Palette(scheme)
        Button(action: action) {
            // As wide as the bold title, so the tabs don't move when another one is on.
            Text(title)
                .font(.system(size: size, weight: .bold))
                .hidden()
                .overlay {
                    Text(title)
                        .font(.system(size: size, weight: isOn ? .bold : .medium))
                        .foregroundStyle(isOn || hovering ? palette.text : palette.secondaryText)
                        .fixedSize()
                }
                .frame(maxHeight: .infinity)
                .overlay(alignment: .bottom) {
                    if isOn {
                        Capsule()
                            .fill(.tint)
                            .frame(height: 2.5)
                    }
                }
                .contentShape(BelowTopEdge())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Where a tab takes clicks: not the top points of the window, so there's always a strip to
/// drag it by.
private struct BelowTopEdge: Shape {
    nonisolated func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY + 13, width: rect.width, height: max(rect.height - 13, 0)))
    }
}

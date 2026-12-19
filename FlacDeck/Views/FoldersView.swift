import SwiftUI

/// Poweramp-style folders: the music folder's subfolders, and inside each one its subfolders
/// and songs. Every level can be played or shuffled as a whole. Folders show as a grid of
/// covers or as a list (the toggle in the toolbar).
struct FoldersView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui

    var body: some View {
        @Bindable var ui = ui
        NavigationStack(path: $ui.folderPages) {
            Group {
                if library.musicFolders.count == 1, let only = library.musicFolders.first, !only.isAvailable {
                    FolderUnavailableView(folder: only)
                } else if let root = library.root {
                    FolderContentView(folder: root, isRoot: true, open: open)
                } else if library.isLoaded {
                    ContentUnavailableView("No music folder", systemImage: "folder",
                                           description: Text("Choose the folder with your music to see it here."))
                        .mainToolbar()
                } else {
                    ProgressView()
                        .mainToolbar()
                }
            }
            .navigationDestination(for: String.self) { folderPath in
                if let musicFolder = library.musicFolder(containing: folderPath), !musicFolder.isAvailable {
                    FolderUnavailableView(folder: musicFolder, backTitle: "Folders")
                } else if let folder = library.folder(at: folderPath) {
                    FolderContentView(folder: folder, isRoot: false, open: open, backTitle: library.parentTitle(of: folderPath))
                } else {
                    ContentUnavailableView("Folder not found", systemImage: "folder.badge.questionmark")
                        .mainToolbar()
                }
            }
        }
        .onChange(of: ui.revealCurrentRequest) {
            revealCurrentFolder()
        }
        .onChange(of: ui.folderToOpen) {
            openRequestedFolder()
        }
        .onAppear {
            if ui.folderToOpen != nil {
                openRequestedFolder()
            } else if ui.revealIsFresh {
                revealCurrentFolder()
            }
        }
    }

    private func open(_ folder: FolderNode) {
        ui.folderPages.append(folder.path)
    }

    /// Opens the folders down to the playing song's folder.
    private func revealCurrentFolder() {
        guard let track = player.currentTrack else { return }
        ui.folderPages = chain(to: track.folder)
    }

    private func openRequestedFolder() {
        guard let target = ui.folderToOpen else { return }
        ui.folderToOpen = nil
        ui.folderPages = chain(to: target)
    }

    private func chain(to target: String) -> [String] {
        library.folderChain(to: target)
    }
}

struct FolderContentView: View {
    let folder: FolderNode
    let isRoot: Bool
    let open: (FolderNode) -> Void
    /// Where the Back button of a folder inside the music folder goes.
    var backTitle = "Folders"
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @State private var selection = Set<Int64>()

    var body: some View {
        let songs = library.songs(in: folder)
        VStack(alignment: .leading, spacing: 14) {
            if !isRoot {
                BackButton(title: backTitle)
                    .pageEdges()
            }
            PageHeader(title: isRoot ? "Folders" : folder.name, subtitle: subtitle) {
                HStack(spacing: 10) {
                    if !folder.children.isEmpty {
                        SegmentedChoice(selection: Binding(get: { settings.folderLayout }, set: { settings.folderLayout = $0 }),
                                        options: [
                                            ChoiceOption(value: FolderLayout.grid, symbol: "square.grid.2x2", help: "Show folders as a grid of covers"),
                                            ChoiceOption(value: FolderLayout.list, symbol: "list.bullet", help: "Show folders as a list"),
                                        ])
                    }
                    PlayShuffleButtons(tracks: library.allSongs(under: folder), context: .folder(folder.path))
                }
            }
            .pageEdges()
            folderList(songs)
        }
        .playerBarInset()
        .navigationTitle(isRoot ? "Folders" : folder.name)
        .navigationBarBackButtonHidden(true)
    }

    private func folderList(_ songs: [Track]) -> some View {
        ScrollViewReader { proxy in
            List(selection: $selection) {
                if !folder.children.isEmpty {
                    Section {
                        if settings.folderLayout == .grid {
                            TileGrid {
                                ForEach(folder.children) { child in
                                    Button {
                                        open(child)
                                    } label: {
                                        FolderTile(folder: child)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(!library.isAvailable(path: child.path + "/"))
                                    .contextMenu {
                                        folderMenu(child)
                                    }
                                }
                            }
                            .padding(.vertical, 8)
                            .selectionDisabled()
                        } else {
                            ForEach(folder.children) { child in
                                Button {
                                    open(child)
                                } label: {
                                    FolderRow(folder: child)
                                }
                                .buttonStyle(.plain)
                                .disabled(!library.isAvailable(path: child.path + "/"))
                                .contextMenu {
                                    folderMenu(child)
                                }
                            }
                        }
                    } header: {
                        if !songs.isEmpty {
                            Text("Folders")
                        }
                    }
                }
                if !songs.isEmpty {
                    Section {
                        ForEach(Array(songs.enumerated()), id: \.element.id) { index, track in
                            SongRow(track: track, number: folder.isSingleAlbum ? (track.trackNumber ?? index + 1) : index + 1)
                                .tag(track.id)
                                .rowHighlight(track.id, in: $selection)
                                .id(track.id)
                        }
                    } header: {
                        if !folder.children.isEmpty {
                            Text("Songs")
                        }
                    }
                }
            }
            .clearScrollBackground()
            // Lines the covers up with the page title.
            .padding(.horizontal, settings.look.page.listEdge ?? 20)
            .contextMenu(forSelectionType: Int64.self) { ids in
                let chosen = songs.filter { ids.contains($0.id) }
                Button(chosen.count > 1 ? "Play \(chosen.count) Songs" : "Play") {
                    play(ids, from: songs)
                }
                SongMenu(tracks: chosen)
            } primaryAction: { ids in
                play(ids, from: songs)
            }
            .onChange(of: ui.revealCurrentRequest) {
                scrollToCurrent(proxy, in: songs)
            }
            .onAppear {
                if ui.revealIsFresh {
                    scrollToCurrent(proxy, in: songs)
                }
            }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if isRoot, !folder.children.isEmpty {
            parts.append(folder.children.count == 1 ? "1 folder" : "\(folder.children.count) folders")
        }
        parts.append(folder.totalCount == 1 ? "1 song" : "\(folder.totalCount.formatted()) songs")
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func folderMenu(_ child: FolderNode) -> some View {
        Button("Play") {
            player.play(library.allSongs(under: child), startAt: 0, shuffled: false, context: .folder(child.path))
        }
        Button("Shuffle") {
            player.shufflePlay(library.allSongs(under: child), context: .folder(child.path))
        }
        SongMenu(tracks: library.allSongs(under: child))
    }

    /// Double-click: this folder's songs become the queue, starting at the clicked one.
    /// Several selected: just those.
    private func play(_ ids: Set<Int64>, from songs: [Track]) {
        player.play(songs, chosen: { ids.contains($0.id) }, context: .folder(folder.path))
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy, in songs: [Track]) {
        guard let current = player.currentTrack, let match = songs.first(where: { $0.path == current.path }) else { return }
        selection = [match.id]
        withAnimation {
            proxy.scrollTo(match.id, anchor: .center)
        }
    }
}

/// A folder as a cover with its name: one cover for an album, four covers for a mix.
struct FolderTile: View {
    let folder: FolderNode
    @Environment(LibraryModel.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        VStack(alignment: .leading, spacing: 9) {
            GeometryReader { geometry in
                FolderCover(folder: folder, side: geometry.size.width, cornerRadius: settings.look.page.coverRadius)
            }
            .aspectRatio(1, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                if settings.look == .gallery {
                    GalleryFolderBadge()
                }
            }
            .tileShadow(scheme)
            VStack(alignment: .leading, spacing: 1) {
                Text(folder.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(FolderUnavailableView.countLine(folder, library: library))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .opacity(library.isAvailable(path: folder.path + "/") ? 1 : 0.5)
        .contentShape(Rectangle())
        .help(library.isAvailable(path: folder.path + "/") ? "" : "Connect the drive to see these songs")
    }
}

struct FolderCover: View {
    let folder: FolderNode
    let side: CGFloat
    var cornerRadius: CGFloat = 8
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let mosaic = folder.mosaicTrackIDs.compactMap { library.track(id: $0) }
        Group {
            if mosaic.count == 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ArtworkView(track: mosaic[0], size: side / 2, cornerRadius: 0)
                        ArtworkView(track: mosaic[1], size: side / 2, cornerRadius: 0)
                    }
                    HStack(spacing: 0) {
                        ArtworkView(track: mosaic[2], size: side / 2, cornerRadius: 0)
                        ArtworkView(track: mosaic[3], size: side / 2, cornerRadius: 0)
                    }
                }
            } else {
                ArtworkView(track: folder.coverTrackID.flatMap { library.track(id: $0) }, size: side, cornerRadius: 0)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct FolderRow: View {
    let folder: FolderNode
    @Environment(LibraryModel.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 12) {
            FolderCover(folder: folder, side: 36, cornerRadius: 6)
            Text(folder.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.text)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(subtitle)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(palette.secondaryText)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.secondaryText.opacity(0.7))
        }
        .frame(height: 46)
        .opacity(library.isAvailable(path: folder.path + "/") ? 1 : 0.5)
        .contentShape(Rectangle())
        .highlightsOnHover()
    }

    private var subtitle: String {
        if !library.isAvailable(path: folder.path + "/") {
            return FolderUnavailableView.countLine(folder, library: library)
        }
        var parts: [String] = []
        if !folder.children.isEmpty {
            parts.append(folder.children.count == 1 ? "1 folder" : "\(folder.children.count) folders")
        }
        parts.append(folder.totalCount == 1 ? "1 song" : "\(folder.totalCount.formatted()) songs")
        return parts.joined(separator: ", ")
    }
}

/// A music folder that isn't there right now: a drive that isn't connected, or a folder
/// macOS won't let FlacDeck read. Its songs are kept and come back when it's there again.
struct FolderUnavailableView: View {
    let folder: MusicFolder
    var backTitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let backTitle {
                BackButton(title: backTitle)
                    .pageEdges()
            }
            ContentUnavailableView {
                Label(folder.state == .noAccess ? "FlacDeck can't read “\(folder.name)”" : "“\(folder.name)” isn't connected",
                      systemImage: folder.path.hasPrefix("/Volumes/") ? "externaldrive.badge.xmark" : "folder.badge.questionmark")
            } description: {
                Text(description)
            }
        }
        .playerBarInset()
        .navigationBarBackButtonHidden(true)
    }

    private var description: String {
        let songs = folder.songCount == 1 ? "Its song comes" : "Its \(folder.songCount.formatted()) songs come"
        if folder.state == .noAccess {
            return "\(songs) back once macOS lets FlacDeck read it: System Settings → Privacy & Security → Files & Folders."
        }
        return "\(songs) back on their own when you connect it.\n\(folder.path)"
    }

    /// "12 songs", or "Not connected" for a music folder that isn't there.
    static func countLine(_ node: FolderNode, library: LibraryModel) -> String {
        if let musicFolder = library.musicFolders.first(where: { $0.path == node.path }), !musicFolder.isAvailable {
            return musicFolder.state == .noAccess ? "Can't be read" : "Not connected"
        }
        return node.totalCount == 1 ? "1 song" : "\(node.totalCount.formatted()) songs"
    }
}

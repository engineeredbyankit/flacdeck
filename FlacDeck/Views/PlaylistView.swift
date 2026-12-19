import AppKit
import SwiftUI

/// One playlist: cover, name, Play / Shuffle / Add Songs, and its songs in order.
/// Drag songs to reorder them; Delete removes the selected ones from the playlist.
struct PlaylistView: View {
    let playlistID: Int64
    @Environment(AppModel.self) private var app
    @Environment(PlaylistModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var selection = Set<String>()
    @State private var showingPicker = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmingDelete = false

    var body: some View {
        let paths = playlists.paths(in: playlistID)
        let rows = playlists.rows(in: playlistID, library: library)
        let tracks = rows.map(\.track)
        Group {
            if let playlist = playlists.playlist(id: playlistID) {
                List(selection: $selection) {
                    header(playlist, tracks: tracks, missing: paths.count - tracks.count)
                        .selectionDisabled()
                        .listRowSeparator(.hidden)
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        SongRow(track: row.track, number: index + 1, showsAlbum: true)
                            .tag(row.id)
                            .rowHighlight(row.id, in: $selection)
                    }
                    .onMove { source, destination in
                        move(source, to: destination, rows: rows, count: paths.count)
                    }
                }
                .clearScrollBackground()
                .padding(.horizontal, settings.look.page.listEdge ?? 0)
                .contextMenu(forSelectionType: String.self) { chosen in
                    let chosenTracks = rows.filter { chosen.contains($0.id) }.map(\.track)
                    Button(chosenTracks.count > 1 ? "Play \(chosenTracks.count) Songs" : "Play") {
                        play(from: chosen, rows: rows)
                    }
                    Button("Remove from Playlist") {
                        remove(chosen, rows: rows)
                    }
                    Divider()
                    SongMenu(tracks: chosenTracks)
                } primaryAction: { chosen in
                    play(from: chosen, rows: rows)
                }
                .onDeleteCommand {
                    remove(selection, rows: rows)
                }
                .modifier(PlaylistsBackButton())
                .fadesUnderToolbar()
                .playerBarInset()
                .navigationTitle(playlist.name)
            } else {
                ContentUnavailableView("Playlist not found", systemImage: "music.note.list",
                                       description: Text("It may have been deleted."))
            }
        }
        .sheet(isPresented: $showingPicker) {
            AddSongsSheet(playlistID: playlistID)
                .sheetBackground()
        }
        .alert("Rename Playlist", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Rename") {
                playlists.rename(playlistID, to: newName)
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this playlist?", isPresented: $confirmingDelete) {
            Button("Delete Playlist", role: .destructive) {
                ui.sidebar = settings.isGlass ? .home : .playlists
                playlists.delete(playlistID)
            }
        } message: {
            Text("The songs stay in your library. Only the playlist goes.")
        }
    }

    private func header(_ playlist: Playlist, tracks: [Track], missing: Int) -> some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        return HStack(alignment: .bottom, spacing: 24) {
            PlaylistCover(tracks: tracks, side: 168, cornerRadius: 12)
                .tileShadow(scheme)
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.name)
                    .font(.system(size: settings.look.page.titleSize, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(palette.text)
                    .lineLimit(2)
                Text(summary(tracks, missing: missing))
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryText)
                HStack(spacing: 8) {
                    PlayShuffleButtons(tracks: tracks, context: .playlist(playlistID))
                    Button {
                        showingPicker = true
                    } label: {
                        Label("Add Songs", systemImage: "plus")
                    }
                    .modifier(PageButtonLook())
                    Menu {
                        Button("Export…") {
                            app.exportPlaylist(playlistID)
                        }
                        Divider()
                        Button("Rename…") {
                            newName = playlist.name
                            renaming = true
                        }
                        Button("Delete Playlist…", role: .destructive) {
                            confirmingDelete = true
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 30, height: 30)
                    }
                    .menuStyle(.button)
                    .modifier(PageButtonLook())
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Export, rename or delete this playlist")
                }
                .padding(.top, 10)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 16)
        .overlay(alignment: .bottomLeading) {
            if tracks.isEmpty {
                Text("This playlist is empty. Add songs from All Songs, Albums or whole folders.")
                    .font(.system(size: 13))
                    .foregroundStyle(palette.secondaryText)
                    .offset(y: 34)
            }
        }
        .padding(.bottom, tracks.isEmpty ? 40 : 0)
    }

    private func summary(_ tracks: [Track], missing: Int) -> String {
        let count = tracks.count == 1 ? "1 song" : "\(tracks.count.formatted()) songs"
        let total = tracks.reduce(0) { $0 + $1.duration }
        var line = tracks.isEmpty ? count : "\(count), \(HomeView.duration(total))"
        let away = tracks.filter { !library.isAvailable($0) }.count
        if away > 0 {
            line += away == 1 ? ". 1 is on a drive that isn't connected" : ". \(away) are on a drive that isn't connected"
        }
        if missing > 0 {
            line += missing == 1 ? ". 1 file is missing" : ". \(missing) files are missing"
        }
        return line
    }

    private func play(from chosen: Set<String>, rows: [PlaylistRow]) {
        player.play(rows.map(\.track), places: rows.indices.filter { chosen.contains(rows[$0].id) },
                    shuffled: false, context: .playlist(playlistID))
    }

    private func remove(_ chosen: Set<String>, rows: [PlaylistRow]) {
        playlists.remove(at: IndexSet(rows.filter { chosen.contains($0.id) }.map(\.index)), from: playlistID)
        selection = []
    }

    /// Rows show only songs still in the library, so their positions are mapped back
    /// to the playlist's full order (missing files keep their place).
    private func move(_ source: IndexSet, to destination: Int, rows: [PlaylistRow], count: Int) {
        let fullSource = IndexSet(source.compactMap { rows.indices.contains($0) ? rows[$0].index : nil })
        let fullDestination = destination < rows.count ? rows[destination].index : count
        playlists.move(from: fullSource, to: fullDestination, in: playlistID)
    }
}

/// "‹ Playlists" above an open playlist, in the looks where playlists open from the Playlists
/// page. Liquid Glass has them all in its sidebar.
private struct PlaylistsBackButton: ViewModifier {
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings

    func body(content: Content) -> some View {
        if settings.isGlass {
            content
        } else {
            VStack(alignment: .leading, spacing: 10) {
                BackButton(title: "Playlists") {
                    ui.sidebar = .playlists
                }
                .pageEdges()
                content
            }
        }
    }
}

/// One cover, or four covers in a square when the playlist has songs from four albums.
struct PlaylistCover: View {
    let tracks: [Track]
    let side: CGFloat
    var cornerRadius: CGFloat = 8

    var body: some View {
        let picks = Self.picks(tracks)
        Group {
            if picks.count == 4 {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ArtworkView(track: picks[0], size: side / 2, cornerRadius: 0)
                        ArtworkView(track: picks[1], size: side / 2, cornerRadius: 0)
                    }
                    HStack(spacing: 0) {
                        ArtworkView(track: picks[2], size: side / 2, cornerRadius: 0)
                        ArtworkView(track: picks[3], size: side / 2, cornerRadius: 0)
                    }
                }
            } else if let first = picks.first {
                ArtworkView(track: first, size: side, cornerRadius: 0)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "music.note.list")
                        .font(.system(size: side * 0.3, weight: .light))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// Up to four songs with covers from different albums.
    static func picks(_ tracks: [Track]) -> [Track] {
        var albums = Set<String>()
        var result: [Track] = []
        for track in tracks where track.hasArtwork {
            let album = track.album.lowercased()
            if albums.insert(album.isEmpty ? "file:" + track.path : album).inserted {
                result.append(track)
                if result.count == 4 { break }
            }
        }
        if result.count < 4, let first = result.first ?? tracks.first {
            return [first]
        }
        return result
    }
}

/// Pick songs for a playlist: from All Songs (search, select all) or whole folders.
struct AddSongsSheet: View {
    let playlistID: Int64
    @Environment(PlaylistModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var mode = Mode.songs
    @State private var query = ""
    @State private var chosen: [String] = []
    @State private var chosenSet = Set<String>()

    enum Mode: String, CaseIterable, Identifiable {
        case songs = "All Songs"
        case folders = "By Folder"
        var id: String { rawValue }
    }

    var body: some View {
        let existing = Set(playlists.paths(in: playlistID))
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Add songs to \(playlists.playlist(id: playlistID)?.name ?? "the playlist")")
                    .font(.headline)
                HStack(spacing: 10) {
                    SegmentedChoice(selection: $mode, options: Mode.allCases.map { ChoiceOption(value: $0, title: $0.rawValue) })
                        .fixedSize()
                    if mode == .songs {
                        FilterField(prompt: "Search songs", text: $query, maxWidth: .infinity)
                    } else {
                        Spacer()
                    }
                    Button(mode == .songs ? "Select All" : "Select All Folders") {
                        selectAll(existing: existing)
                    }
                    .buttonStyle(CapsuleButtonStyle())
                }
            }
            .padding(18)
            Divider()
            Group {
                if mode == .songs {
                    songList(existing: existing)
                } else {
                    folderList(existing: existing)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text(chosen.isEmpty ? "No songs selected" : (chosen.count == 1 ? "1 song selected" : "\(chosen.count) songs selected"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if !chosen.isEmpty {
                    Button("Clear") {
                        chosen = []
                        chosenSet = []
                    }
                    .buttonStyle(.link)
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .quietTint()
                Button(chosen.isEmpty ? "Add Songs" : (chosen.count == 1 ? "Add 1 Song" : "Add \(chosen.count) Songs")) {
                    playlists.add(paths: chosen, to: playlistID)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty)
            }
            .padding(18)
        }
        .frame(width: 640, height: 580)
    }

    private func songList(existing: Set<String>) -> some View {
        let tracks = query.trimmingCharacters(in: .whitespaces).isEmpty ? library.tracks : library.search(query)
        return List(tracks) { track in
            let inPlaylist = existing.contains(track.path)
            Toggle(isOn: binding(for: [track.path], existing: existing)) {
                HStack(spacing: 12) {
                    ArtworkView(track: track, size: 36, cornerRadius: 6)
                    names(track.title, track.displayArtist)
                    Spacer(minLength: 8)
                    if inPlaylist {
                        note("In playlist")
                    }
                }
            }
            .toggleStyle(CheckRowStyle())
            .padding(.vertical, 3)
            .disabled(inPlaylist)
        }
        .scrollContentBackground(.hidden)
    }

    private func folderList(existing: Set<String>) -> some View {
        let folders = library.flattenedFolders()
        return List(folders) { item in
            let paths = library.allSongs(under: item.node).map(\.path)
            Toggle(isOn: binding(for: paths, existing: existing)) {
                HStack(spacing: 12) {
                    FolderCover(folder: item.node, side: 36, cornerRadius: 6)
                    names(item.node.name)
                    Spacer(minLength: 8)
                    note(item.node.totalCount == 1 ? "1 song" : "\(item.node.totalCount.formatted()) songs")
                }
            }
            .toggleStyle(CheckRowStyle())
            .padding(.vertical, 3)
            .padding(.leading, CGFloat(item.depth) * 20)
            .disabled(paths.allSatisfy { existing.contains($0) })
        }
        .scrollContentBackground(.hidden)
    }

    /// Like a song in any other list.
    private func names(_ title: String, _ detail: String? = nil) -> some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        return VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.text)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .monospacedDigit()
            .foregroundStyle(Palette(scheme, glass: settings.isGlass).secondaryText)
    }

    /// On when every one of `paths` (not already in the playlist) is chosen.
    private func binding(for paths: [String], existing: Set<String>) -> Binding<Bool> {
        let candidates = paths.filter { !existing.contains($0) }
        return Binding(
            get: { !candidates.isEmpty && candidates.allSatisfy { chosenSet.contains($0) } },
            set: { on in
                if on {
                    for path in candidates where chosenSet.insert(path).inserted {
                        chosen.append(path)
                    }
                } else {
                    let removed = Set(candidates)
                    chosen.removeAll { removed.contains($0) }
                    chosenSet.subtract(removed)
                }
            }
        )
    }

    private func selectAll(existing: Set<String>) {
        let source: [Track]
        if mode == .songs {
            source = query.trimmingCharacters(in: .whitespaces).isEmpty ? library.tracks : library.search(query)
        } else {
            source = library.root.map { library.allSongs(under: $0) } ?? []
        }
        for track in source where !existing.contains(track.path) && chosenSet.insert(track.path).inserted {
            chosen.append(track.path)
        }
    }
}

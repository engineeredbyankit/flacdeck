import SwiftUI

/// Every playlist as a cover or in a list, for the looks without the playlists on the side
/// (Gallery and Studio).
struct PlaylistsView: View {
    @Environment(PlaylistModel.self) private var playlists
    @Environment(UIState.self) private var ui

    var body: some View {
        let all = playlists.playlists
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Playlists", subtitle: all.count == 1 ? "1 playlist" : "\(all.count.formatted()) playlists") {
                HStack(spacing: 10) {
                    if !all.isEmpty {
                        LayoutToggle(page: .playlists)
                    }
                    Button {
                        ui.newPlaylistRequest += 1
                    } label: {
                        Label("New Playlist", systemImage: "plus")
                    }
                    .modifier(PageButtonLook())
                }
            }
            .pageEdges()
            if all.isEmpty {
                ContentUnavailableView("No playlists yet", systemImage: "music.note.list",
                                       description: Text("Make one with New Playlist, or right-click any song and choose Add to Playlist."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TilesOrRows(page: .playlists, items: all) { playlist in
                    PlaylistTile(playlist: playlist)
                } row: { playlist in
                    PlaylistsRow(playlist: playlist)
                }
            }
        }
        .playerBarInset()
        .navigationTitle("Playlists")
    }
}

/// A playlist's cover with its name and how many songs it has. Right-click for its menu.
struct PlaylistTile: View {
    let playlist: Playlist
    @Environment(PlaylistModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        let tracks = playlists.tracks(in: playlist.id, library: library)
        Button {
            ui.sidebar = .playlist(playlist.id)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                GeometryReader { geometry in
                    PlaylistCover(tracks: tracks, side: geometry.size.width, cornerRadius: settings.look.page.coverRadius)
                }
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    PlayingBadge(context: .playlist(playlist.id))
                }
                .tileShadow(scheme)
                VStack(alignment: .leading, spacing: 1) {
                    Text(playlist.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Text(tracks.count == 1 ? "1 song" : "\(tracks.count.formatted()) songs")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(playlist.name)")
        .contextMenu {
            PlaylistMenu(id: playlist.id)
        }
    }
}

/// The same as a row.
private struct PlaylistsRow: View {
    let playlist: Playlist
    @Environment(PlaylistModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui

    var body: some View {
        let tracks = playlists.tracks(in: playlist.id, library: library)
        Button {
            ui.sidebar = .playlist(playlist.id)
        } label: {
            PageRow(title: playlist.name, detail: AllSongsView.summary(tracks), context: .playlist(playlist.id)) {
                PlaylistCover(tracks: tracks, side: 36, cornerRadius: 6)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            PlaylistMenu(id: playlist.id)
        }
    }
}

/// A playlist's right-click menu. RootView asks for the new name and before deleting.
struct PlaylistMenu: View {
    let id: Int64
    @Environment(AppModel.self) private var app
    @Environment(PlaylistModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui

    var body: some View {
        Button("Play") {
            player.play(playlists.tracks(in: id, library: library), startAt: 0, shuffled: false, context: .playlist(id))
        }
        Button("Shuffle") {
            player.shufflePlay(playlists.tracks(in: id, library: library), context: .playlist(id))
        }
        Divider()
        Button("Export…") {
            app.exportPlaylist(id)
        }
        Button("Rename…") {
            ui.askToRename(playlist: id, named: playlists.playlist(id: id)?.name ?? "")
        }
        Button("Delete Playlist…", role: .destructive) {
            ui.deletingPlaylist = id
        }
    }
}

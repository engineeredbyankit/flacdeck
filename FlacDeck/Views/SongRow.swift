import AppKit
import SwiftUI

/// One song in a list: number (or a speaker when it's playing), cover, title, artist, format, length.
struct SongRow: View {
    let track: Track
    var number: Int?
    var showsAlbum = false
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryModel.self) private var library
    @Environment(ThemeModel.self) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        let isCurrent = player.currentTrack?.path == track.path
        // A song on a drive that isn't connected (in a playlist or the queue) shows greyed out.
        let isAvailable = library.isAvailable(track)
        // In lists without numbers the covers line up with the page's title, and the playing song
        // has its speaker on the cover.
        let speakerOnCover = number == nil
        HStack(spacing: 12) {
            if !speakerOnCover {
                ZStack(alignment: .trailing) {
                    if isCurrent {
                        Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.accent(for: scheme, settings: settings))
                    } else if let number {
                        Text("\(number)")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                .frame(width: 24, alignment: .trailing)
            }

            ArtworkView(track: track, size: 36, cornerRadius: 6)
                .overlay {
                    if speakerOnCover, isCurrent {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(.black.opacity(0.55))
                            .overlay {
                                Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                    }
                }

            VStack(alignment: .leading, spacing: 1) {
                Text(track.title)
                    .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                Text(showsAlbum ? "\(track.displayArtist) — \(track.displayAlbum)" : track.displayArtist)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if !isAvailable {
                Image(systemName: "externaldrive.badge.xmark")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .help("On a drive that isn't connected")
            }
            FormatLabel(track: track)
            Text(Format.time(track.duration))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(palette.secondaryText)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.vertical, 3)
        .opacity(isAvailable ? 1 : 0.45)
        .contentShape(Rectangle())
        // The line under it starts at the title, with a number in front or without.
        .alignmentGuide(.listRowSeparatorLeading) { _ in speakerOnCover ? 48 : 84 }
    }
}

/// Right-click menu items for songs.
struct SongMenu: View {
    let tracks: [Track]
    @Environment(PlayerController.self) private var player
    @Environment(PlaylistModel.self) private var playlists
    @Environment(FavoritesModel.self) private var favorites
    @Environment(LibraryModel.self) private var library
    @Environment(UIState.self) private var ui

    var body: some View {
        if let first = tracks.first {
            let anyAvailable = tracks.contains(where: library.isAvailable)
            Button("Play Next") {
                player.playNext(tracks)
            }
            .disabled(!anyAvailable)
            Button("Add to Queue") {
                player.addToQueue(tracks)
            }
            .disabled(!anyAvailable)
            // Songs opened from outside the library (Finder) can't go in playlists or Favorites.
            let inLibrary = tracks.filter(\.isInLibrary)
            if !inLibrary.isEmpty {
                // Several songs: Remove only when every one of them is a favorite.
                let allFavorites = inLibrary.allSatisfy(favorites.contains)
                Button(allFavorites ? "Remove from Favorites" : "Add to Favorites") {
                    favorites.set(!allFavorites, for: inLibrary)
                }
                Menu("Add to Playlist") {
                    ForEach(playlists.playlists) { playlist in
                        Button(playlist.name) {
                            playlists.add(paths: inLibrary.map(\.path), to: playlist.id)
                        }
                    }
                    if !playlists.playlists.isEmpty {
                        Divider()
                    }
                    Button("New Playlist") {
                        playlists.create(named: "New Playlist", paths: inLibrary.map(\.path))
                    }
                }
            }
            if tracks.count == 1, first.isInLibrary {
                Divider()
                if let album = library.album(of: first) {
                    Button("Go to Album") {
                        ui.open(album: album.id)
                    }
                }
                let artists = Catalog.artistNames(of: first)
                if artists.count == 1, let name = artists.first {
                    Button("Go to Artist") {
                        ui.open(artist: Catalog.artistID(name))
                    }
                } else if artists.count > 1 {
                    Menu("Go to Artist") {
                        ForEach(artists, id: \.self) { name in
                            Button(name) {
                                ui.open(artist: Catalog.artistID(name))
                            }
                        }
                    }
                }
                Button("Go to Folder") {
                    ui.open(folder: first.folder)
                }
            }
            Divider()
            if tracks.count == 1 {
                Button("Get Info") {
                    ui.infoTrack = first
                }
                Button("Import Lyrics File…") {
                    AppModel.shared.importLyrics(for: first)
                }
            }
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(tracks.filter(library.isAvailable).map(\.url))
            }
            .disabled(!anyAvailable)
            Button("Copy File Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(tracks.map(\.filePath).joined(separator: "\n"), forType: .string)
            }
            .disabled(first.path.isEmpty)
        }
    }
}

import SwiftUI

/// The heart: adds the song to Favorites, or takes it out. Filled and blue when it's in.
struct HeartButton: View {
    let track: Track?
    /// The symbol's size in points.
    var size: CGFloat = 13
    @Environment(FavoritesModel.self) private var favorites
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        let isFavorite = track.map(favorites.contains) ?? false
        // A song opened from Finder that isn't in the library can't be a favorite.
        let canChange = track?.isInLibrary ?? false
        Button {
            if let track {
                favorites.toggle(track)
            }
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(isFavorite ? palette.on : palette.secondaryText)
                .frame(width: size * 2, height: size * 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canChange)
        .opacity(track == nil ? 0 : (canChange ? 1 : 0.35))
        .help(canChange ? (isFavorite ? "Remove from Favorites" : "Add to Favorites") : "Only songs in your music folders can be favorites")
        .accessibilityLabel(isFavorite ? "Remove from Favorites" : "Add to Favorites")
    }
}

/// The songs marked with the heart, newest first. Delete takes the selected ones out.
struct FavoritesView: View {
    @Environment(FavoritesModel.self) private var favorites
    @Environment(LibraryModel.self) private var library
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var selection = Set<String>()

    var body: some View {
        let tracks = favorites.tracks(library: library)
        List(selection: $selection) {
            header(tracks, missing: favorites.paths.count - tracks.count)
                .selectionDisabled()
                .listRowSeparator(.hidden)
            ForEach(Array(tracks.enumerated()), id: \.element.path) { index, track in
                SongRow(track: track, number: index + 1, showsAlbum: true)
                    .tag(track.path)
            }
        }
        .clearScrollBackground()
        .contextMenu(forSelectionType: String.self) { chosen in
            let chosenTracks = tracks.filter { chosen.contains($0.path) }
            if !chosenTracks.isEmpty {
                Button(chosenTracks.count > 1 ? "Play \(chosenTracks.count) Songs" : "Play") {
                    play(from: chosen, tracks: tracks)
                }
                Divider()
                SongMenu(tracks: chosenTracks)
            }
        } primaryAction: { chosen in
            play(from: chosen, tracks: tracks)
        }
        .onDeleteCommand {
            favorites.set(false, for: tracks.filter { selection.contains($0.path) })
            selection = []
        }
        .playerBarInset()
        .navigationTitle("Favorites")
    }

    private func header(_ tracks: [Track], missing: Int) -> some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Favorites")
                .font(.system(size: 28, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(palette.text)
            Text(summary(tracks, missing: missing))
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryText)
            if !tracks.isEmpty {
                PlayShuffleButtons(tracks: tracks, context: .favorites)
                    .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 6)
        .padding(.bottom, 16)
    }

    private func summary(_ tracks: [Track], missing: Int) -> String {
        guard !tracks.isEmpty || missing > 0 else {
            return "Nothing here yet. Click the heart on a playing song, or right-click any song and choose Add to Favorites."
        }
        let count = tracks.count == 1 ? "1 song" : "\(tracks.count.formatted()) songs"
        var line = tracks.isEmpty ? count : "\(count), \(HomeView.duration(tracks.reduce(0) { $0 + $1.duration }))"
        if missing > 0 {
            line += missing == 1 ? ". 1 file is missing" : ". \(missing) files are missing"
        }
        return line
    }

    private func play(from chosen: Set<String>, tracks: [Track]) {
        player.play(tracks, chosen: { chosen.contains($0.path) }, shuffled: false, context: .favorites)
    }
}

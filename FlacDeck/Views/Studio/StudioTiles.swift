import SwiftUI

/// An artist on the Artists page: a round picture with the name centered under it.
struct StudioArtistTile: View {
    let artist: Artist
    @Environment(LibraryModel.self) private var library
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme)
        VStack(spacing: 9) {
            GeometryReader { geometry in
                let side = geometry.size.width
                ArtworkView(track: artist.coverTrackID.flatMap { library.track(id: $0) }, size: side, cornerRadius: side / 2)
            }
            .aspectRatio(1, contentMode: .fit)
            .tileShadow(scheme)
            VStack(spacing: 1) {
                Text(artist.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
                Text(ArtistDetailView.counts(artist))
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .help("Open \(artist.name)")
    }
}

/// A wide tile on Home: a small cover flush at the left, the name, and a play button on the
/// right under the pointer.
struct StudioWideTile<Cover: View>: View {
    let title: String
    var detail = ""
    /// Where the music plays from when it's this, for the speaker and the pause button.
    var context: PlayContext?
    let open: () -> Void
    var play: (() -> Void)?
    /// The cover, at the size given.
    @ViewBuilder let cover: (CGFloat) -> Cover
    @Environment(PlayerController.self) private var player
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    static var height: CGFloat { 64 }

    var body: some View {
        let palette = Palette(scheme)
        let colors = StudioColors(scheme)
        let isSource = context != nil && player.context == context && player.currentTrack != nil
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        ZStack(alignment: .trailing) {
            Button(action: open) {
                HStack(spacing: 12) {
                    cover(Self.height)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        if !detail.isEmpty {
                            Text(detail)
                                .font(.system(size: 12))
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.trailing, hovering && play != nil || isSource ? 54 : 12)
                .frame(height: Self.height)
                .background(hovering ? colors.tileHover : colors.tile)
                .clipShape(shape)
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .help("Open \(title)")
            if let play, hovering {
                let pauses = isSource && player.isPlaying
                Button {
                    if isSource {
                        player.togglePlayPause()
                    } else {
                        play()
                    }
                } label: {
                    Image(systemName: pauses ? "pause.fill" : "play.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.onMetal)
                        .offset(x: pauses ? 0 : 1)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(palette.metal))
                        .contentShape(Circle())
                }
                .buttonStyle(MetalPressStyle())
                .padding(.trailing, 13)
                .help(pauses ? "Pause" : "Play \(title)")
                .accessibilityLabel(pauses ? "Pause" : "Play \(title)")
            } else if isSource, let context {
                PlayingMark(context: context)
                    .padding(.trailing, 22)
                    .allowsHitTesting(false)
            }
        }
        .onHover { hovering = $0 }
    }
}

/// A song as a cover. Clicking it plays the row it's in from there.
struct StudioSongTile: View {
    let track: Track
    let play: () -> Void
    @Environment(PlayerController.self) private var player
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let palette = Palette(scheme)
        let isCurrent = player.currentTrack?.path == track.path
        Button(action: play) {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geometry in
                    ArtworkView(track: track, size: geometry.size.width, cornerRadius: PageStyle.studio.coverRadius)
                }
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .bottomTrailing) {
                    if hovering || isCurrent {
                        Image(systemName: isCurrent ? (player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill") : "play.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(.black.opacity(0.65)))
                            .padding(7)
                    }
                }
                .tileShadow(scheme)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Text(track.displayArtist)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Play \(track.title)")
        .contextMenu {
            SongMenu(tracks: [track])
        }
    }
}

/// A list of songs on Home, without lines: the row under the pointer gets a soft box. Clicking
/// a song plays the list from there.
struct StudioSongList: View {
    let title: String
    let tracks: [Track]
    let notes: [String]
    @Environment(PlayerController.self) private var player

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StudioSectionTitle(title)
                .padding(.bottom, 6)
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                Row(track: track, note: notes.indices.contains(index) ? notes[index] : "") {
                    player.play(tracks, startAt: index, shuffled: false, context: .home)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private struct Row: View {
        let track: Track
        let note: String
        let play: () -> Void
        @Environment(PlayerController.self) private var player
        @Environment(\.colorScheme) private var scheme
        @State private var hovering = false

        var body: some View {
            let palette = Palette(scheme)
            let isCurrent = player.currentTrack?.path == track.path
            Button(action: play) {
                HStack(spacing: 11) {
                    ArtworkView(track: track, size: 38, cornerRadius: 6)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        Text(track.displayArtist)
                            .font(.system(size: 12))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if isCurrent {
                        Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.tint)
                            .accessibilityLabel(player.isPlaying ? "Playing" : "Paused")
                    } else {
                        Text(note)
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize()
                    }
                }
                .frame(height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background {
                if hovering {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(StudioColors(scheme).rowHover)
                        .padding(.horizontal, -7)
                }
            }
            .onHover { hovering = $0 }
            .help("Play \(track.title)")
            .contextMenu {
                SongMenu(tracks: [track])
            }
        }
    }
}

/// "Recently played", over a part of a page.
struct StudioSectionTitle: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(Palette(scheme).text)
    }
}

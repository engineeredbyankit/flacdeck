import SwiftUI

/// Up Next on brushed silver: the next song large, the ones after it numbered. Drag to reorder,
/// Delete or the x to take one out, double-click (or Play Now) to jump to it.
struct GlassUpNext: View {
    /// The card is as high as its songs need, up to this.
    let maxHeight: CGFloat
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(PlaylistModel.self) private var playlists
    @Environment(LibraryModel.self) private var library

    private let ink = Palette(.light, glass: true)

    var body: some View {
        let upcoming = player.upNext
        let places = Dictionary(uniqueKeysWithValues: upcoming.enumerated().map { ($0.element.id, $0.offset + 1) })
        VStack(alignment: .leading, spacing: 10) {
            header(upcoming)
                .padding(.horizontal, 18)
            if upcoming.isEmpty {
                Text(player.repeatMode == .one ? "This song repeats." : "Nothing after this song. Use Play Next or Add to Queue on any song.")
                    .font(.system(size: 13))
                    .foregroundStyle(ink.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 12)
            } else {
                UpNextSongs(entries: upcoming, rowHeight: 54) { entry in
                    GlassUpNextRow(entry: entry, place: places[entry.id] ?? 0) {
                        player.removeFromUpNext([entry.id])
                    }
                }
                .padding(.horizontal, 4)
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 22)
                    }
                }
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: upcoming.isEmpty ? nil : min(maxHeight, 182 + CGFloat(upcoming.count - 1) * 54))
        .silverCard(cornerRadius: 20)
    }

    private func header(_ upcoming: [QueueEntry]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Text("Up Next")
                    .font(.system(size: 18, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(ink.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !upcoming.isEmpty {
                    Button("Save as Playlist") {
                        ui.saveUpNextRequest += 1
                    }
                    .disabled(!upcoming.contains(where: \.track.isInLibrary))
                    .help("Save these songs as a playlist, in this order")
                    Button("Clear") {
                        player.clearUpNext()
                    }
                    .help("Take every song after this one out of the queue")
                }
            }
            .buttonStyle(SilverCapsuleStyle())
            .frame(minHeight: 28)
            let line = sourceLine(upcoming.count)
            if !line.isEmpty {
                Text(line)
                    .font(.system(size: 12))
                    .foregroundStyle(ink.secondaryText)
                    .lineLimit(1)
                    .help(line)
            }
        }
    }

    /// "From Late Night Phere, 70 songs left"
    private func sourceLine(_ count: Int) -> String {
        let source = PlaySource.name(player.context, playlists: playlists, library: library).map { "From \($0)" }
        let left = count == 0 ? nil : (count == 1 ? "1 song left" : "\(count.formatted()) songs left")
        return [source, left].compactMap(\.self).joined(separator: ", ")
    }
}

private struct GlassUpNextRow: View {
    let entry: QueueEntry
    /// 1 for the next song, which is shown large.
    let place: Int
    let onRemove: () -> Void
    @State private var hovering = false

    private let ink = Palette(.light, glass: true)

    var body: some View {
        let isNext = place == 1
        HStack(spacing: isNext ? 13 : 10) {
            if !isNext {
                Text("\(place)")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(ink.secondaryText)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: 24)
            }
            ArtworkView(track: entry.track, size: isNext ? 68 : 40, cornerRadius: isNext ? 9 : 7)
                .shadow(color: .black.opacity(isNext ? 0.28 : 0), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 1) {
                if isNext {
                    Text("Next")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(ink.on)
                }
                Text(entry.track.title)
                    .font(.system(size: isNext ? 16 : 13, weight: isNext ? .bold : .semibold))
                    .foregroundStyle(ink.text)
                    .lineLimit(1)
                Text(entry.track.displayArtist)
                    .font(.system(size: 12))
                    .foregroundStyle(ink.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            // The format under the time, so the name has the room.
            VStack(alignment: .trailing, spacing: isNext ? 5 : 2) {
                timeOrRemove
                FormatLabel(track: entry.track)
                    .padding(.trailing, entry.track.isHiRes ? 0 : -6)
            }
        }
        .padding(.leading, isNext ? 10 : 2)
        .padding(.trailing, 10)
        .frame(height: isNext ? 88 : 54)
        .background {
            if isNext {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(.white.opacity(0.42))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(.white.opacity(0.6), lineWidth: 1)
                    }
            }
        }
        .contentShape(Rectangle())
        .listRowSeparator(.hidden)
        .onHover { hovering = $0 }
        .help("\(entry.track.title), \(entry.track.displayArtist)")
    }

    /// The song's length, or while the pointer is on the row, the button that takes it out.
    private var timeOrRemove: some View {
        ZStack(alignment: .trailing) {
            Text(Format.time(entry.track.duration))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(ink.secondaryText)
                .fixedSize()
                .opacity(hovering ? 0 : 1)
            if hovering {
                Button {
                    onRemove()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(ink.secondaryText)
                }
                .buttonStyle(.plain)
                .help("Remove from Up Next")
                .accessibilityLabel("Remove from Up Next")
            }
        }
    }
}

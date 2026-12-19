import SwiftUI

/// Up Next on brushed silver: the next song large, the ones after it numbered. Drag to reorder,
/// Delete or the x to take one out, double-click (or Play Now) to jump to it. Minimized, it's a
/// slim bar with the next song.
struct GlassUpNext: View {
    /// The card is as high as its songs need, up to this.
    let maxHeight: CGFloat
    let isMinimized: Bool
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerController.self) private var player
    @Environment(UIState.self) private var ui
    @Environment(PlaylistModel.self) private var playlists
    @Environment(LibraryModel.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let ink = Palette(.light, glass: true)
    private static let barHeight: CGFloat = 58

    var body: some View {
        let upcoming = player.upNextStart
        let cardHeight = upcoming.isEmpty ? nil : min(maxHeight, 182 + CGFloat(upcoming.count - 1) * 54)
        let cornerRadius: CGFloat = isMinimized ? 17 : 20
        // The card keeps its height while it opens and closes, and what doesn't fit is cut off.
        ZStack(alignment: .top) {
            if isMinimized {
                bar(upcoming.first?.track)
                    .transition(Self.barFade)
            } else {
                card(upcoming)
                    .frame(height: cardHeight)
                    .transition(Self.cardFade)
            }
        }
        .frame(height: isMinimized ? Self.barHeight : cardHeight, alignment: .top)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .silverCard(cornerRadius: cornerRadius)
    }

    // One is gone before the other is there, so their words never lie on top of each other.
    static let cardFade = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.06)),
                                                   removal: .opacity.animation(.easeOut(duration: 0.16)))
    static let barFade = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.14)),
                                                  removal: .opacity.animation(.easeOut(duration: 0.1)))

    private func card(_ upcoming: [QueueEntry]) -> some View {
        VStack(alignment: .leading, spacing: upcoming.isEmpty ? 10 : 0) {
            header(upcoming)
                .padding(.horizontal, 18)
            if upcoming.isEmpty {
                Text(player.repeatMode == .one ? emptyLine : "\(emptyLine) Use Play Next or Add to Queue on any song.")
                    .font(.system(size: 13))
                    .foregroundStyle(ink.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 12)
            } else {
                UpNextSongs(entries: upcoming, rowHeight: 54) { entry, isSelected in
                    GlassUpNextRow(entry: entry, place: (upcoming.firstIndex { $0.id == entry.id } ?? 0) + 1, isSelected: isSelected) {
                        player.removeFromUpNext([entry.id])
                    }
                }
            }
        }
        .padding(.top, 16)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// The next song and nothing more. A click anywhere opens the card again.
    private func bar(_ next: Track?) -> some View {
        Button {
            setMinimized(false)
        } label: {
            HStack(spacing: 11) {
                if let next {
                    ArtworkView(track: next, size: 38, cornerRadius: 7)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Up Next")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(ink.on)
                    // One text, so a long title takes the artist's room first.
                    let title = Text(next?.title ?? emptyLine)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ink.text)
                    let artist = Text(next?.displayArtist ?? "")
                        .font(.system(size: 12))
                        .foregroundStyle(ink.secondaryText)
                    Text("\(title)  \(artist)")
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.up")
                    .modifier(SilverDisc())
            }
            .padding(.leading, next == nil ? 18 : 10)
            .padding(.trailing, 15)
            .frame(height: Self.barHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show Up Next")
        .accessibilityLabel("Show Up Next")
        .accessibilityValue(next.map { "\($0.title), \($0.displayArtist)" } ?? emptyLine)
    }

    private func setMinimized(_ isOn: Bool) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) {
            settings.upNextMinimized = isOn
        }
    }

    private var emptyLine: String {
        player.repeatMode == .one ? "This song repeats." : "Nothing after this song."
    }

    private func header(_ upcoming: [QueueEntry]) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            // In a small window the two buttons are in a menu.
            ViewThatFits(in: .horizontal) {
                titleRow {
                    if !upcoming.isEmpty {
                        saveButton(upcoming)
                            .help("Save these songs as a playlist, in this order")
                        clearButton
                            .help("Take every song after this one out of the queue")
                    }
                }
                titleRow {
                    if !upcoming.isEmpty {
                        Menu {
                            saveButton(upcoming)
                            clearButton
                        } label: {
                            Image(systemName: "ellipsis")
                                .accessibilityLabel("Up Next options")
                        }
                        .menuStyle(.button)
                        .buttonStyle(SilverDiscStyle())
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Save these songs as a playlist, or clear them")
                    }
                }
            }
            .buttonStyle(SilverCapsuleStyle())
            .frame(minHeight: 28)
            let line = sourceLine(player.upNextCount)
            if !line.isEmpty {
                Text(line)
                    .font(.system(size: 12))
                    .foregroundStyle(ink.secondaryText)
                    .lineLimit(1)
                    .help(line)
            }
        }
    }

    private func titleRow(@ViewBuilder buttons: () -> some View) -> some View {
        HStack(spacing: 6) {
            Text("Up Next")
                .font(.system(size: 18, weight: .bold))
                .tracking(-0.2)
                .foregroundStyle(ink.text)
                .lineLimit(1)
            Spacer(minLength: 4)
            buttons()
            if settings.showLyrics {
                Button {
                    setMinimized(true)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(SilverDiscStyle())
                .help("Minimize Up Next, so the lyrics have the whole height")
                .accessibilityLabel("Minimize Up Next")
            }
        }
    }

    private func saveButton(_ upcoming: [QueueEntry]) -> some View {
        Button("Save as Playlist") {
            ui.saveUpNextRequest += 1
        }
        .disabled(!upcoming.contains(where: \.track.isInLibrary))
    }

    private var clearButton: some View {
        Button("Clear") {
            player.clearUpNext()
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
    let isSelected: Bool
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
                // Selected it's a shade darker, like the rows under it, and stays a card.
                let card = RoundedRectangle(cornerRadius: 13, style: .continuous)
                card.fill(isSelected ? ink.selectedRow : .white.opacity(0.42))
                    .overlay(card.strokeBorder(.white.opacity(0.6), lineWidth: 1))
            } else if isSelected {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(ink.selectedRow)
                    .padding(.vertical, RowShape.gap)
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

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Lyrics for the playing song. Synced lyrics follow the song; clicking a line jumps to it.
struct LyricsPanel: View {
    let track: Track
    @Environment(LyricsStore.self) private var store
    @State private var pasting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .sheet(isPresented: $pasting) {
            PasteLyricsSheet(track: track)
                .sheetBackground()
        }
    }

    /// How the lyrics' source reads after "Synced lyrics" or "Lyrics" in the header.
    static func sourcePhrase(_ source: String) -> String {
        switch source {
        case "Added by you": "added by you"
        case "Saved in the song file": "from the song file"
        case "lrc file next to the song": "from the .lrc file next to the song"
        case "txt file next to the song": "from the .txt file next to the song"
        default: "from \(source)"
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "quote.bubble")
            Text(store.lyrics?.synced == true ? "Synced lyrics" : "Lyrics")
            if let source = store.lyrics?.source {
                Text(Self.sourcePhrase(source))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Menu {
                Button("Search Again") {
                    store.searchAgain(for: track)
                }
                Button("Import Lyrics File…") {
                    AppModel.shared.importLyrics(for: track)
                }
                Button("Paste or Type Lyrics…") {
                    pasting = true
                }
                if store.lyrics?.source == "Added by you" || store.lyrics?.source == "lrclib.net" {
                    Button("Forget These Lyrics") {
                        store.forget(track)
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .tint(.secondary)
            .fixedSize()
            .help("Lyrics options")
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var content: some View {
        if store.trackPath != track.path {
            ProgressView()
                .controlSize(.small)
        } else {
            switch store.state {
            case .idle, .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for lyrics…")
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 8)
            case .found(let lyrics):
                if lyrics.instrumental || lyrics.lines.isEmpty {
                    Text("Instrumental")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 8)
                } else {
                    LyricsLines(lyrics: lyrics)
                        // Every song starts at its first line, not where the last one was scrolled to.
                        .id(track.path)
                }
            case .missing:
                VStack(alignment: .leading, spacing: 10) {
                    Text("No lyrics found for this song")
                        .font(.title3.weight(.semibold))
                    Text("FlacDeck looked for an .lrc file next to the song, the song's own tags and lrclib.net. You can import a file or paste them in, and they'll stay with this song.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Import File…") {
                            AppModel.shared.importLyrics(for: track)
                        }
                        Button("Paste Lyrics…") {
                            pasting = true
                        }
                        Button("Search Again") {
                            store.searchAgain(for: track)
                        }
                    }
                    .quietTint()
                }
                .frame(maxWidth: 420, alignment: .leading)
                .padding(.top, 8)
            }
        }
    }
}

/// Now Playing can give the lyrics the whole height: what's under them folds into a slim bar.
enum LyricsRoom {
    static func give(_ isOn: Bool) {
        withAnimation(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .smooth(duration: 0.35)) {
            AppSettings.shared.lyricsHaveRoom = isOn
        }
    }

    // One is gone before the other is there, so their words never lie on top of each other.
    static let openFade = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.06)),
                                                   removal: .opacity.animation(.easeOut(duration: 0.16)))
    static let barFade = AnyTransition.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.14)),
                                                  removal: .opacity.animation(.easeOut(duration: 0.1)))
}

extension EnvironmentValues {
    /// The size of synced lyrics. Plain ones and the space between lines go with it.
    @Entry var lyricSize: CGFloat = 22
}

struct LyricsLines: View {
    let lyrics: Lyrics
    @Environment(\.lyricSize) private var size
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var height: CGFloat = 0

    /// How much the sung line grows.
    private static let growth: CGFloat = 1.1
    /// Where it stands: about a third from the top.
    private static let place: CGFloat = 0.35

    /// The line that's sung. A quarter second early, so it lights up as it's sung, not after.
    private var currentLine: Int? {
        lyrics.index(at: player.position + 0.25)
    }

    var body: some View {
        let current = currentLine
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: (lyrics.synced ? 14 : 8) * size / 22) {
                    ForEach(lyrics.lines) { line in
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(lyrics.synced ? .system(size: size, weight: .bold) : .system(size: size * 17 / 22, weight: .semibold))
                            .tracking(-0.25)
                            .foregroundStyle(style(for: line, current: current))
                            // The sung line grows a little, without moving the others.
                            .scaleEffect(lyrics.synced && line.id == current ? Self.growth : 1, anchor: .leading)
                            .animation(.smooth(duration: 0.3), value: current)
                            // Room for that, so a long line isn't cut off at the end.
                            .containerRelativeFrame(.horizontal, alignment: .leading) { width, _ in
                                lyrics.synced ? width / Self.growth : width
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if let time = line.time {
                                    player.seek(to: time)
                                }
                            }
                            .id(line.id)
                    }
                }
                .padding(.vertical, 28)
            }
            .scrollIndicators(.hidden)
            .modifier(FadedEdges())
            .onChange(of: current) { _, newValue in
                guard let newValue else { return }
                withAnimation(.smooth(duration: 0.45)) {
                    proxy.scrollTo(newValue, anchor: UnitPoint(x: 0, y: Self.place))
                }
            }
            .onAppear {
                if let current {
                    proxy.scrollTo(current, anchor: UnitPoint(x: 0, y: Self.place))
                }
            }
            // More or less room (the window, or Up Next opens and closes): the sung line stays at
            // its place in the new height. That one comes at once, the list takes a moment to get
            // there, and the line goes along.
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .task(id: height) {
                let start = Date.now
                while !Task.isCancelled, start.timeIntervalSinceNow > -0.5 {
                    if let line = currentLine {
                        proxy.scrollTo(line, anchor: UnitPoint(x: 0, y: Self.place))
                    }
                    try? await Task.sleep(for: .milliseconds(8))
                }
            }
        }
    }

    private func style(for line: LyricLine, current: Int?) -> AnyShapeStyle {
        let palette = Palette(scheme, glass: settings.isGlass)
        guard lyrics.synced, let current else {
            return AnyShapeStyle(palette.text)
        }
        if line.id == current {
            return settings.usesCoverColors ? AnyShapeStyle(.tint) : AnyShapeStyle(palette.lyricCurrent)
        }
        if line.id < current {
            return AnyShapeStyle(palette.lyricPast)
        }
        return AnyShapeStyle(palette.lyricNext)
    }
}

/// Lines fade out at the top and bottom instead of being cut through. They're gone a little before
/// the edge, so there's never half a line there.
private struct FadedEdges: ViewModifier {
    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.3), .init(color: .black, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 30)
                Color.black
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .clear, location: 0.78), .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 48)
            }
        }
    }
}

/// Type or paste lyrics for one song. LRC with times ([01:23.45]) follows the song.
struct PasteLyricsSheet: View {
    let track: Track
    @Environment(LyricsStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lyrics for “\(track.title)”")
                .font(.headline)
            Text("Paste plain lyrics, or LRC lyrics with times like [01:23.45] so they follow the song.")
                .font(.callout)
                .foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .frame(minHeight: 280)
            if let problem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
            HStack {
                Button("Open .lrc File…") {
                    openFile()
                }
                Spacer()
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Save") {
                    if store.save(text: text, for: track) != nil {
                        dismiss()
                    } else {
                        problem = "There's no text to save."
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .songTint()
            }
            .quietTint()
        }
        .padding(20)
        .frame(width: 540)
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = AppModel.lyricsFileTypes
        panel.allowsMultipleSelection = false
        panel.directoryURL = track.url.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url, let loaded = TextFile.read(url) {
            text = loaded
        }
    }
}

import SwiftUI

/// Songs or folders dragged from Finder onto a FlacDeck window play (AppModel.open(files:)).
/// While they hover over the window, its edge lights up.
struct MusicDrop: ViewModifier {
    var cornerRadius: CGFloat
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                let files = urls.filter(\.isFileURL)
                guard !files.isEmpty else { return false }
                app.open(files: files)
                return true
            } isTargeted: { targeted in
                isTargeted = targeted
            }
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Palette(scheme, glass: settings.isGlass).on, lineWidth: 3)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
            }
    }
}

extension View {
    /// Music dragged from Finder onto this window plays.
    func playsDroppedMusic(cornerRadius: CGFloat = 12) -> some View {
        modifier(MusicDrop(cornerRadius: cornerRadius))
    }
}

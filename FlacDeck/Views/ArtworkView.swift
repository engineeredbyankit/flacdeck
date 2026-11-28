import AppKit
import SwiftUI

/// A song's cover, decoded in the background, with a music-note placeholder.
struct ArtworkView: View {
    let track: Track?
    var size: CGFloat
    var cornerRadius: CGFloat = 5
    @State private var image: CGImage?
    @State private var imagePath: String?

    /// Covers are made at a few fixed sizes, so lists and grids share them.
    static func pixelSize(for size: CGFloat) -> Int {
        let needed = Int((size * 2).rounded(.up))
        for bucket in [64, 128, 256, 512] where needed <= bucket {
            return bucket
        }
        return 1024
    }

    var body: some View {
        let pixels = Self.pixelSize(for: size)
        // A cover already in memory shows at once, without waiting for the task below.
        let shown: CGImage? = {
            if let track, imagePath == track.path, let image {
                return image
            }
            return track.flatMap { ArtworkStore.shared.cachedCGImage(for: $0, pixelSize: pixels) }
        }()
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.quaternary)
            if let shown {
                Image(decorative: shown, scale: 2)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: max(size * 0.38, 9), weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .task(id: TaskKey(path: track?.path, pixels: pixels)) {
            guard let track else {
                image = nil
                imagePath = nil
                return
            }
            if let loaded = await ArtworkStore.shared.cgImage(for: track, pixelSize: pixels) {
                image = loaded
                imagePath = track.path
            }
        }
    }

    private struct TaskKey: Equatable {
        var path: String?
        var pixels: Int
    }
}

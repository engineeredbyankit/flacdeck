import SwiftUI

/// A cover that fills a frame of any shape, cut at the sides or at the top and bottom.
struct GalleryCover: View {
    let track: Track?
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        ArtworkView(track: track, size: max(width, height), cornerRadius: 0)
            .frame(width: max(width, 1), height: max(height, 1))
            .clipped()
    }
}

/// Darkens the bottom of a cover, so white text reads on it whatever the picture.
struct GalleryScrim: View {
    /// For big tiles with several lines of text: dark from higher up.
    var tall = false

    var body: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(0), location: tall ? 0.08 : 0.30),
            .init(color: .black.opacity(tall ? 0.58 : 0.62), location: tall ? 0.42 : 0.66),
            .init(color: .black.opacity(tall ? 0.88 : 0.86), location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }
}

/// An artist on the Artists page: a tall portrait card.
struct GalleryArtistTile: View {
    let artist: Artist
    @Environment(LibraryModel.self) private var library
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageStyle.gallery.coverRadius, style: .continuous)
        GeometryReader { geometry in
            GalleryCover(track: artist.coverTrackID.flatMap { library.track(id: $0) },
                         width: geometry.size.width, height: geometry.size.height)
        }
        .aspectRatio(0.66, contentMode: .fit)
        .overlay(GalleryScrim())
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 2) {
                Text(artist.name)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(ArtistDetailView.counts(artist))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
            }
            .padding(14)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(scheme == .dark ? 0.08 : 0), lineWidth: 1))
        .contentShape(shape)
        .help("Open \(artist.name)")
    }
}

/// Marks a cover as a folder, in its corner.
struct GalleryFolderBadge: View {
    var body: some View {
        Image(systemName: "folder.fill")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(Circle().fill(.black.opacity(0.6)))
            .padding(8)
            .accessibilityHidden(true)
    }
}

/// A wide tile with its name on the cover (PlaceTile on Gallery's Home).
struct GalleryBanner<Cover: View>: View {
    let title: String
    let kind: String
    let size: CGSize
    @ViewBuilder var cover: () -> Cover
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PageStyle.gallery.coverRadius, style: .continuous)
        cover()
            .frame(width: max(size.width, 1), height: max(size.height, 1))
            .clipped()
            .overlay(GalleryScrim())
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    Text(kind)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .lineLimit(1)
                .padding(14)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(scheme == .dark ? 0.08 : 0), lineWidth: 1))
            .contentShape(shape)
    }
}

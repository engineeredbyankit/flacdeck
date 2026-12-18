import SwiftUI

/// An artist on the Artists page: a tall portrait card.
struct GalleryArtistTile: View {
    let artist: Artist

    var body: some View {
        ArtistRow(artist: artist)
    }
}

import SwiftUI

/// An artist on the Artists page: a round picture.
struct StudioArtistTile: View {
    let artist: Artist

    var body: some View {
        ArtistRow(artist: artist)
    }
}

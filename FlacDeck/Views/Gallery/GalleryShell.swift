import SwiftUI

/// The Gallery look: the player in a panel on the left, the sections as tabs along the top.
struct GalleryShell: View {
    @Environment(UIState.self) private var ui

    var body: some View {
        PageContent()
    }
}

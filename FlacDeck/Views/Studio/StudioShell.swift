import SwiftUI

/// The Studio look: small section icons on the left, the page in the middle, the player and Up Next on the right.
struct StudioShell: View {
    @Environment(UIState.self) private var ui

    var body: some View {
        PageContent()
    }
}

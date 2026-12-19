import AppKit
import SwiftUI

/// The search field at the top of the sidebar. ⌘F focuses it, Escape clears it.
struct SearchBox: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(palette.secondaryText)
            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused(focused)
                .onExitCommand {
                    text = ""
                }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(palette.secondaryText)
                }
                .buttonStyle(.plain)
                .help("Clear the search")
                .accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(palette.field))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search songs")
        .help("Search titles, artists, albums and folders (⌘F)")
    }
}

/// A new window puts the cursor in its first text field, and Space would type there instead of
/// playing. This takes it out again, once, when the window first gets the keyboard. From then on
/// a click or ⌘F puts it there.
private struct StartsWithoutCursor: ViewModifier {
    var focused: FocusState<Bool>.Binding
    @State private var isSettled = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                // The look was changed in a window that's in use: nothing to take back.
                if MainWindow.isKey { isSettled = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
                guard !isSettled, let window = note.object as? NSWindow, MainWindow.contains(window) else { return }
                isSettled = true
                // A click into the field is what made the window take the keyboard.
                if NSApplication.shared.currentEvent?.type == .leftMouseDown { return }
                DispatchQueue.main.async {
                    focused.wrappedValue = false
                }
            }
    }
}

extension View {
    /// See StartsWithoutCursor. For the search field of a look that shows it at once.
    func startsWithoutCursor(_ focused: FocusState<Bool>.Binding) -> some View {
        modifier(StartsWithoutCursor(focused: focused))
    }
}

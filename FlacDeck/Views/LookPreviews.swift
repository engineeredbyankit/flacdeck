import SwiftUI

/// A row of choices with a small drawing of each, for Settings. Click one, or use the left and
/// right arrow keys.
struct PreviewChoice<Value: Hashable, Preview: View>: View {
    struct Option {
        let value: Value
        let title: String
        var detail = ""
    }

    let name: String
    @Binding var selection: Value
    let options: [Option]
    /// How wide each drawing is.
    let width: CGFloat
    @ViewBuilder var preview: (Value) -> Preview
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focused: Bool

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(alignment: .top, spacing: 12) {
            ForEach(options, id: \.value) { option in
                let isOn = option.value == selection
                Button {
                    selection = option.value
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        preview(option.value)
                            .frame(width: width, height: width / 1.55)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(palette.chipBorder.opacity(0.6), lineWidth: 1)
                            }
                            // The ring around the one that's on, with a little air inside it.
                            .padding(4)
                            .overlay {
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(isOn ? palette.silver : .clear, lineWidth: 2)
                            }
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(isOn ? palette.text : palette.secondaryText)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(option.title)
                                    .font(.system(size: 12, weight: isOn ? .semibold : .regular))
                                    .foregroundStyle(palette.text)
                                    .lineLimit(1)
                                if !option.detail.isEmpty {
                                    Text(option.detail)
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.secondaryText)
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        .padding(.leading, 5)
                    }
                    .frame(width: width + 8, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .help(option.title)
                .accessibilityLabel(option.detail.isEmpty ? option.title : "\(option.title). \(option.detail)")
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(4)
        // Like the system's own choices: part of the Tab order when Keyboard navigation is on.
        .focusable(interactions: .activate)
        .focused($focused)
        .focusEffectDisabled()
        .overlay {
            if focused {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.on.opacity(0.8), lineWidth: 2)
            }
        }
        .padding(-4)
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        .animation(.easeOut(duration: 0.15), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }

    private func move(_ step: Int) -> KeyPress.Result {
        guard let index = options.firstIndex(where: { $0.value == selection }), options.indices.contains(index + step) else { return .handled }
        selection = options[index + step].value
        return .handled
    }
}

/// One of the three looks as a tiny window: where its sections and its player are.
struct LookPreview: View {
    let look: WindowStyle
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch look {
        case .glass:
            GlassPreview(left: Color(hex: 0x4E86BC), right: Color(hex: 0x8458B8))
        case .gallery:
            gallery
        case .studio:
            studio
        }
    }

    private var ink: PreviewInk { PreviewInk(isDark: scheme == .dark) }

    /// The player on the left, the sections along the top.
    private var gallery: some View {
        PreviewCanvas(width: 124) {
            ink.window
            ink.panel.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).place(5, 5, 35, 70)
            PreviewCover(index: 0).place(9, 9, 27, 27)
            ink.line.clipShape(Capsule()).place(9, 41, 20, 3)
            ink.faint.clipShape(Capsule()).place(9, 47, 27, 2)
            Circle().fill(ink.metal).place(17.5, 54, 10, 10)
            ForEach(0..<4, id: \.self) { index in
                (index == 0 ? ink.line : ink.faint).clipShape(Capsule()).place(47 + CGFloat(index) * 17, 9, 12, 3)
            }
            ink.line.clipShape(Capsule()).place(47, 20, 32, 5)
            ForEach(0..<6, id: \.self) { index in
                PreviewCover(index: index + 1).place(47 + CGFloat(index % 3) * 25, 31 + CGFloat(index / 3) * 25, 21, 21)
            }
        }
    }

    /// Section icons on the left, the player and Up Next on the right.
    private var studio: some View {
        PreviewCanvas(width: 124) {
            ink.window
            ForEach(0..<5, id: \.self) { index in
                (index == 0 ? ink.line : ink.faint).clipShape(RoundedRectangle(cornerRadius: 1.5)).place(6, 11 + CGFloat(index) * 10, 5, 5)
            }
            ink.line.clipShape(Capsule()).place(19, 10, 26, 4)
            ForEach(0..<6, id: \.self) { index in
                PreviewCover(index: index).place(19 + CGFloat(index % 3) * 20, 20 + CGFloat(index / 3) * 20, 17, 17)
            }
            ForEach(0..<2, id: \.self) { index in
                ink.faint.clipShape(Capsule()).place(19, 63 + CGFloat(index) * 6, 57, 2)
            }
            ink.panel.clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous)).place(83, 5, 36, 70)
            PreviewCover(index: 2).place(89, 10, 24, 24)
            Circle().fill(ink.metal).place(97, 38, 8, 8)
            ForEach(0..<4, id: \.self) { index in
                PreviewCover(index: index + 3).place(88, 51 + CGFloat(index) * 6, 4, 4)
                ink.faint.clipShape(Capsule()).place(95, 52 + CGFloat(index) * 6, 19, 2)
            }
        }
    }
}

/// The Liquid Glass look as a tiny window, with these two colors shining in at the top.
struct GlassPreview: View {
    let left: Color
    let right: Color
    /// Colors the sheets of glass as well, as the playing song does.
    var tint: Color = .clear
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let isDark = scheme == .dark
        let ink = PreviewInk(isDark: isDark)
        let glass = ink.glass
        PreviewCanvas(width: 124) {
            LinearGradient(colors: [left, right], startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: isDark ? [.black.opacity(0.30), .black.opacity(0.94)] : [.white.opacity(0.35), .white.opacity(0.94)],
                           startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.72))
            sheet(glass, radius: 5).place(4, 4, 27, 72)
            ForEach(0..<5, id: \.self) { index in
                (index == 0 ? ink.line : ink.faint).clipShape(Capsule()).place(9, 15 + CGFloat(index) * 8, 17, 2.5)
            }
            PreviewCover(index: 0).place(38, 9, 22, 22)
            ink.line.clipShape(Capsule()).place(64, 14, 24, 4)
            ink.faint.clipShape(Capsule()).place(64, 21, 16, 2)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0xECEEF2), Color(hex: 0xB4B9C2)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .place(96, 12, 22, 14)
            ForEach(0..<5, id: \.self) { index in
                PreviewCover(index: index + 1).place(38 + CGFloat(index) * 16.5, 38, 14, 14)
            }
            sheet(glass, radius: 5).place(38, 61, 80, 13)
            PreviewCover(index: 0).place(41, 63.5, 8, 8)
            Circle().fill(ink.metal).place(74, 63.5, 8, 8)
        }
    }

    private func sheet(_ glass: Color, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return shape.fill(glass)
            .overlay(shape.fill(tint.opacity(0.30)))
            .overlay(shape.strokeBorder(.white.opacity(scheme == .dark ? 0.28 : 0.8), lineWidth: 0.6))
    }
}

private struct PreviewInk {
    let isDark: Bool

    var window: Color { Palette(dark: isDark).windowTop }
    var panel: Color { isDark ? Color(hex: 0x2A2D34) : Color(hex: 0xE4E7EC) }
    var glass: Color { isDark ? .white.opacity(0.17) : .white.opacity(0.62) }
    var line: Color { isDark ? .white.opacity(0.85) : .black.opacity(0.70) }
    var faint: Color { isDark ? .white.opacity(0.30) : .black.opacity(0.22) }
    var metal: LinearGradient { Palette(dark: isDark).metal }
}

/// A cover in a drawing: a plain square in one of a few calm colors.
private struct PreviewCover: View {
    let index: Int

    private static let colors: [UInt32] = [0x3D6C8F, 0xC07A45, 0x55846B, 0x9A5266, 0x6A62A0, 0xB9A25A, 0x4B8A93]

    var body: some View {
        let color = Color(hex: Self.colors[index % Self.colors.count])
        GeometryReader { geometry in
            RoundedRectangle(cornerRadius: max(geometry.size.width * 0.13, 1), style: .continuous)
                .fill(LinearGradient(colors: [color.mix(with: .white, amount: 0.18), color], startPoint: .top, endPoint: .bottom))
        }
    }
}

/// Draws in a space `width` points wide and 80 high, scaled to whatever room there is.
private struct PreviewCanvas<Content: View>: View {
    let width: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                content()
            }
            .frame(width: width, height: 80, alignment: .topLeading)
            .scaleEffect(x: geometry.size.width / width, y: geometry.size.height / 80, anchor: .topLeading)
        }
        .accessibilityHidden(true)
    }
}

private extension View {
    func place(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> some View {
        frame(width: width, height: height)
            .offset(x: x, y: y)
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings → Equalizer: the curve of the sound, a fader for each band, bass and treble knobs,
/// and presets.
struct EqualizerView: View {
    @Environment(PlayerController.self) private var player
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    @State private var group = PresetGroup.popular
    @State private var isNaming = false
    @State private var newName = ""
    /// How an import went.
    @State private var importNote: String?

    private enum PresetGroup: Hashable {
        case normal, popular, own
    }

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        let equalizer = settings.equalizer
        let current = equalizer.preset(among: settings.equalizerPresets)
        VStack(alignment: .leading, spacing: 12) {
            header(palette, equalizer, current)
            EqualizerCurve(gains: equalizer.gains, isOn: equalizer.isOn)
                .frame(height: 92)
                .background(card(palette))
            HStack(spacing: 0) {
                ForEach(EqualizerSettings.labels.indices, id: \.self) { index in
                    EqualizerFader(label: EqualizerSettings.labels[index], isOn: equalizer.isOn, value: Binding(
                        get: { settings.equalizer.bands[index] },
                        set: { gain in change { $0.bands[index] = gain } }
                    ))
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 6)
            .background(card(palette))
            HStack(alignment: .top, spacing: 12) {
                HStack(spacing: 14) {
                    EqualizerKnob(label: "Bass", isOn: equalizer.isOn, value: Binding(
                        get: { settings.equalizer.bass },
                        set: { gain in change { $0.bass = gain } }
                    ))
                    EqualizerKnob(label: "Treble", isOn: equalizer.isOn, value: Binding(
                        get: { settings.equalizer.treble },
                        set: { gain in change { $0.treble = gain } }
                    ))
                }
                .padding(.horizontal, 16)
                .frame(height: 156)
                .background(card(palette))
                presets(palette, current)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .frame(height: 156)
                    .background(card(palette))
            }
            Text("Double-click a fader or knob to put it back at 0. The preamp turns the music down by as much as the curve goes up, so nothing clips. While the equalizer is on, the music isn't bit-perfect. Off, it plays untouched.")
                .font(.system(size: 11))
                .foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(palette.text)
        .padding(20)
        .onAppear { showGroup(of: current) }
    }

    private func card(_ palette: Palette) -> some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(palette.card)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
    }

    private func header(_ palette: Palette, _ equalizer: EqualizerSettings, _ current: EqualizerPreset?) -> some View {
        HStack(spacing: 10) {
            Toggle("Equalizer", isOn: Binding(get: { settings.equalizer.isOn }, set: { on in
                withAnimation(.easeOut(duration: 0.2)) { change(turnsOn: false) { $0.isOn = on } }
            }))
            .toggleStyle(.checkbox)
            .switchTint()
            .font(.system(size: 13, weight: .semibold))
            Text(current?.name ?? "Custom")
                .font(.system(size: 13))
                .foregroundStyle(palette.secondaryText)
                .lineLimit(1)
            Spacer()
            let preamp = equalizer.peak(sampleRate: 48_000)
            Text("Preamp \(preamp < 0.05 ? "0" : "−" + preamp.formatted(.number.precision(.fractionLength(1)))) dB")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(palette.secondaryText)
                .help("Set by itself: as much as the curve goes up, so nothing clips")
            Button("Save…") {
                newName = ""
                isNaming = true
            }
            .buttonStyle(CapsuleButtonStyle())
            .disabled(current != nil)
            .help("Save these settings as a preset of your own")
            .popover(isPresented: $isNaming, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("Name", text: $newName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                            .onSubmit { save() }
                        Button("Save") { save() }
                            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Text("A preset of yours with the same name is replaced.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
            }
            Button("Reset") {
                withAnimation(.snappy(duration: 0.3)) {
                    change(turnsOn: false) { $0.use(EqualizerPreset.normal[0]) }
                }
            }
            .buttonStyle(CapsuleButtonStyle())
            .disabled(equalizer.gains.allSatisfy { $0 == 0 })
            .help("Put everything back at 0")
        }
    }

    private func presets(_ palette: Palette, _ current: EqualizerPreset?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SegmentedChoice(selection: $group, options: [
                    ChoiceOption(value: PresetGroup.normal, title: "Normal"),
                    ChoiceOption(value: PresetGroup.popular, title: "Popular"),
                    ChoiceOption(value: PresetGroup.own, title: "Yours"),
                ])
                Spacer(minLength: 4)
                Button("Import…") { importPresets() }
                    .buttonStyle(CapsuleButtonStyle())
                    .help("Presets from Poweramp, EasyEffects, Rockbox and foobar2000, and settings from AutoEq, Equalizer APO and Room EQ Wizard")
            }
            if let importNote, group == .own {
                Text(importNote)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(importNote)
            }
            let list = switch group {
            case .normal: EqualizerPreset.normal
            case .popular: EqualizerPreset.popular
            case .own: settings.equalizerPresets
            }
            if list.isEmpty, importNote == nil {
                Text("Move the faders and press Save…, or import a preset from Poweramp, AutoEq, foobar2000 and others.")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                WrappingLayout(spacing: 6) {
                    ForEach(list) { preset in
                        PresetChip(preset: preset, isSelected: preset == current, delete: group == .own ? { delete(preset) } : nil) {
                            withAnimation(.snappy(duration: 0.3)) {
                                change { $0.use(preset) }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.automatic)
        }
        .padding(.top, 10)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    /// Moving something or choosing a preset while the equalizer is off turns it on: otherwise
    /// nothing would be heard.
    private func change(turnsOn: Bool = true, _ edit: (inout EqualizerSettings) -> Void) {
        var new = settings.equalizer
        edit(&new)
        if turnsOn, new.gains.contains(where: { $0 != 0 }) { new.isOn = true }
        guard new != settings.equalizer else { return }
        settings.equalizer = new
        player.setEqualizer(new)
    }

    private func showGroup(of preset: EqualizerPreset?) {
        guard let preset, preset.name != "Flat" else { return }
        group = settings.equalizerPresets.contains(preset) ? .own : (EqualizerPreset.popular.contains(preset) ? .popular : .normal)
    }

    private func save() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let equalizer = settings.equalizer
        let preset = EqualizerPreset(name: name, bands: equalizer.bands, bass: equalizer.bass, treble: equalizer.treble)
        if let index = settings.equalizerPresets.firstIndex(where: { $0.name == name }) {
            settings.equalizerPresets[index] = preset
        } else {
            settings.equalizerPresets.append(preset)
        }
        isNaming = false
        group = .own
    }

    private func importPresets() {
        let panel = NSOpenPanel()
        panel.title = "Import Equalizer Settings"
        panel.message = "Pick presets from Poweramp or EasyEffects (.json), Rockbox (.cfg) or foobar2000 (.feq), or settings from AutoEq, Equalizer APO or Room EQ Wizard (.txt)."
        panel.prompt = "Import"
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.json, .plainText] + ["pa-eq-preset", "cfg", "feq"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK else { return }
        let (note, only) = settings.importEqualizerPresets(from: panel.urls)
        importNote = note
        group = .own
        // One preset plays right away. With more, you pick.
        if let only {
            withAnimation(.snappy(duration: 0.3)) {
                change { $0.use(only) }
            }
        }
    }

    private func delete(_ preset: EqualizerPreset) {
        importNote = nil
        settings.equalizerPresets.removeAll { $0.name == preset.name }
    }
}

private func decibels(_ value: Double) -> String {
    value == 0 ? "0" : value.formatted(.number.precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false)))
}

/// Drags and double-clicks move in half dB steps.
private func snapped(_ value: Double) -> Double {
    let range = EqualizerSettings.range
    return min(max((value * 2).rounded() / 2, range.lowerBound), range.upperBound)
}

// MARK: Curve

/// What the whole equalizer does to the sound, from 20 Hz to 20 kHz.
private struct EqualizerCurve: View {
    let gains: [Double]
    let isOn: Bool
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        let color = isOn ? palette.on : palette.secondaryText
        let line = CurveShape(gains: AnimatableGains(gains), isFilled: false)
        ZStack {
            // Lines at +12, 0 and -12, and at 100 Hz, 1 kHz and 10 kHz.
            GeometryReader { area in
                Path { path in
                    for gain in [-12.0, 0, 12] {
                        let y = CurveShape.y(gain, height: area.size.height)
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: area.size.width, y: y))
                    }
                    for frequency in [100.0, 1000, 10_000] {
                        let x = area.size.width * CurveShape.x(frequency)
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x, y: area.size.height))
                    }
                }
                .stroke(palette.line, lineWidth: 1)
            }
            CurveShape(gains: AnimatableGains(gains), isFilled: true)
                .fill(color.opacity(isOn ? 0.20 : 0.10))
            line.stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .shadow(color: isOn ? palette.on.opacity(scheme == .dark ? 0.8 : 0.3) : .clear, radius: 5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The gains as something SwiftUI can animate, so the curve moves along with the faders.
private struct AnimatableGains: VectorArithmetic {
    var values: [Double]

    init(_ values: [Double]) { self.values = values }

    static var zero: AnimatableGains { AnimatableGains([]) }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }
    mutating func scale(by factor: Double) { values = values.map { $0 * factor } }

    private static func combine(_ a: AnimatableGains, _ b: AnimatableGains, _ with: (Double, Double) -> Double) -> AnimatableGains {
        AnimatableGains((0..<max(a.values.count, b.values.count)).map { index in
            with(index < a.values.count ? a.values[index] : 0, index < b.values.count ? b.values[index] : 0)
        })
    }

    static func + (a: AnimatableGains, b: AnimatableGains) -> AnimatableGains { combine(a, b, +) }
    static func - (a: AnimatableGains, b: AnimatableGains) -> AnimatableGains { combine(a, b, -) }
}

private struct CurveShape: Shape {
    var gains: AnimatableGains
    let isFilled: Bool

    var animatableData: AnimatableGains {
        get { gains }
        set { gains = newValue }
    }

    /// 20 Hz to 20 kHz as 0 to 1, every octave equally wide.
    static func x(_ frequency: Double) -> Double { log(frequency / 20) / log(1000) }

    static func y(_ gain: Double, height: CGFloat) -> CGFloat { height / 2 - CGFloat(gain / 15) * height / 2 }

    func path(in rect: CGRect) -> Path {
        var equalizer = EqualizerSettings()
        guard gains.values.count == equalizer.gains.count else { return Path() }
        equalizer.bands = Array(gains.values.dropLast(2))
        equalizer.bass = gains.values[gains.values.count - 2]
        equalizer.treble = gains.values[gains.values.count - 1]
        let rate = 48_000.0
        let filters = equalizer.curve(sampleRate: rate)
        return Path { path in
            let points = 130
            for index in 0...points {
                let part = Double(index) / Double(points)
                let frequency = 20 * pow(1000, part)
                let gain = filters.reduce(0) { $0 + $1.decibels(at: frequency, sampleRate: rate) }
                // Neighbors turned all the way up add up to more than the card shows.
                let point = CGPoint(x: rect.width * part, y: min(max(Self.y(gain, height: rect.height), 2), rect.height - 2))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            if isFilled {
                path.addLine(to: CGPoint(x: rect.width, y: rect.height / 2))
                path.addLine(to: CGPoint(x: 0, y: rect.height / 2))
                path.closeSubpath()
            }
        }
    }
}

// MARK: Controls

/// The look of the fader caps and the knobs: dark metal in dark mode, silver in light mode.
private struct CapMetal {
    let palette: Palette

    var face: LinearGradient {
        palette.isDark
            ? LinearGradient(colors: [Color(hex: 0x4A4E56), Color(hex: 0x24262B), Color(hex: 0x15161A)], startPoint: .top, endPoint: .bottom)
            : LinearGradient(colors: [.white, Color(hex: 0xE4E6EA), Color(hex: 0xC3C6CC)], startPoint: .top, endPoint: .bottom)
    }

    var edge: Color { palette.isDark ? .white.opacity(0.22) : .black.opacity(0.22) }

    /// The lit line: blue while the equalizer is on.
    func light(_ isOn: Bool) -> Color { isOn ? palette.on : palette.secondaryText }

    func glow(_ isOn: Bool) -> Color { isOn ? palette.on.opacity(palette.isDark ? 0.9 : 0.35) : .clear }
}

/// One band: its gain, a tall fader with 0 in the middle, and its frequency.
private struct EqualizerFader: View {
    let label: String
    let isOn: Bool
    @Binding var value: Double
    @State private var grabbed: Double?
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    private let height: CGFloat = 180
    private let cap = CGSize(width: 26, height: 40)

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        let metal = CapMetal(palette: palette)
        let travel = height - cap.height
        // From the middle: up is below zero on screen.
        let offset = -CGFloat(value / EqualizerSettings.range.upperBound) * travel / 2
        VStack(spacing: 7) {
            Text(decibels(value))
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(value == 0 ? palette.secondaryText : palette.text)
            ZStack {
                // Marks at +12, +6, 0, -6 and -12.
                ForEach(-2..<3, id: \.self) { mark in
                    HStack(spacing: 20) {
                        Circle().frame(width: 2.5, height: 2.5)
                        Circle().frame(width: 2.5, height: 2.5)
                    }
                    .foregroundStyle(palette.secondaryText.opacity(mark == 0 ? 0.9 : 0.45))
                    .offset(y: CGFloat(mark) * travel / 4)
                }
                Capsule()
                    .fill(palette.isDark ? Color.black.opacity(0.65) : Color.black.opacity(0.14))
                    .overlay(Capsule().strokeBorder(palette.line, lineWidth: 1))
                    .frame(width: 6, height: height)
                Capsule()
                    .fill(metal.light(isOn).opacity(isOn ? 0.9 : 0.5))
                    .frame(width: 2, height: abs(offset))
                    .offset(y: offset / 2)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(metal.face)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(metal.edge, lineWidth: 1))
                    .overlay {
                        Capsule()
                            .fill(metal.light(isOn))
                            .frame(width: 16, height: 2.5)
                            .shadow(color: metal.glow(isOn), radius: 4)
                    }
                    .frame(width: cap.width, height: cap.height)
                    .shadow(color: palette.knobShadow, radius: 3, y: 2)
                    .offset(y: offset)
            }
            .frame(width: 44, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        // Holding the cap moves it from where it is; a click beside it brings it there.
                        if grabbed == nil {
                            let isOnCap = abs(drag.startLocation.y - (height / 2 + offset)) <= cap.height / 2
                            grabbed = isOnCap ? value : Double(height / 2 - drag.startLocation.y) / Double(travel) * 24
                        }
                        let moved = Double(-drag.translation.height / travel) * 24
                        let new = snapped((grabbed ?? value) + moved)
                        if new != value { value = new }
                    }
                    .onEnded { _ in grabbed = nil }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { withAnimation(.snappy(duration: 0.2)) { value = 0 } })
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.secondaryText)
        }
        .opacity(isOn ? 1 : 0.6)
        .modifier(GainAccessibility(name: "\(label) hertz", value: $value))
    }
}

/// Bass or treble: a round knob with a lit mark. Drag up or to the right to turn it up.
private struct EqualizerKnob: View {
    let label: String
    let isOn: Bool
    @Binding var value: Double
    @State private var grabbed: Double?
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme
    private let size: CGFloat = 58

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        let metal = CapMetal(palette: palette)
        let part = value / EqualizerSettings.range.upperBound
        VStack(spacing: 7) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
            ZStack {
                // Three quarters of a circle, with 0 at the top.
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(palette.track, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle()
                    .trim(from: min(0.375, 0.375 + part * 0.375), to: max(0.375, 0.375 + part * 0.375))
                    .stroke(metal.light(isOn), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .shadow(color: metal.glow(isOn), radius: 4)
                    .opacity(value == 0 ? 0 : 1)
                Circle()
                    .fill(metal.face)
                    .overlay(Circle().strokeBorder(metal.edge, lineWidth: 1))
                    .shadow(color: palette.knobShadow, radius: 3, y: 2)
                    .padding(7)
                Capsule()
                    .fill(metal.light(isOn))
                    .frame(width: 2.5, height: 10)
                    .shadow(color: metal.glow(isOn), radius: 4)
                    .offset(y: -size / 2 + 15)
                    .rotationEffect(.degrees(part * 135))
            }
            .frame(width: size, height: size)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        let start = grabbed ?? value
                        grabbed = start
                        // 120 points from one end to the other.
                        let new = snapped(start + Double(drag.translation.width - drag.translation.height) / 5)
                        if new != value { value = new }
                    }
                    .onEnded { _ in grabbed = nil }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { withAnimation(.snappy(duration: 0.2)) { value = 0 } })
            Text(value == 0 ? "0 dB" : "\(decibels(value)) dB")
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(value == 0 ? palette.secondaryText : palette.text)
                .frame(width: 52)
        }
        .opacity(isOn ? 1 : 0.6)
        .modifier(GainAccessibility(name: label, value: $value))
    }
}

/// VoiceOver reads a fader or knob as one control, and changes it by 1 dB.
private struct GainAccessibility: ViewModifier {
    let name: String
    @Binding var value: Double

    func body(content: Content) -> some View {
        content
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue("\(value.formatted()) decibels")
            .accessibilityAdjustableAction { direction in
                value = snapped(value + (direction == .increment ? 1 : -1))
            }
    }
}

// MARK: Presets

private struct PresetChip: View {
    let preset: EqualizerPreset
    let isSelected: Bool
    /// Only your own can be deleted.
    let delete: (() -> Void)?
    let action: () -> Void
    @State private var isHovering = false
    @Environment(AppSettings.self) private var settings
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let palette = Palette(scheme, glass: settings.isGlass)
        HStack(spacing: 0) {
            Button(action: action) {
                Text(preset.name)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .frame(maxWidth: 190)
                    .fixedSize()
                    .padding(.leading, 10)
                    .padding(.trailing, delete == nil ? 10 : 4)
                    .frame(height: 25)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            if let delete {
                Button(action: delete) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .opacity(isHovering ? 0.9 : 0.5)
                        .frame(width: 20, height: 25)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Delete this preset")
                .accessibilityLabel("Delete \(preset.name)")
            }
        }
        .foregroundStyle(isSelected ? palette.on : palette.text)
        .background(Capsule().fill(isSelected ? palette.on.opacity(0.16) : (isHovering ? palette.selection : palette.card)))
        .overlay(Capsule().strokeBorder(isSelected ? palette.on.opacity(0.7) : palette.line, lineWidth: 1).allowsHitTesting(false))
        .onHover { isHovering = $0 }
        .help(preset.origin ?? preset.name)
    }
}

/// Puts views next to each other, and on a new line when one is full.
private struct WrappingLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, origin) in zip(subviews, arrange(subviews, width: bounds.width).origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            line = max(line, size.height)
        }
        return (origins, CGSize(width: widest, height: y + line))
    }
}

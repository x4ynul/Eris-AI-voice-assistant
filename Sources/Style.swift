import SwiftUI

// The colours, named once for both themes. Each follows the appearance of the window it is in. The same as in windows/style.py.

/// How the window looks. Pop-ups over other apps, the orb and the map stay dark.
enum Appearance: String, CaseIterable {
    case dark, light, system
    var title: String { self == .system ? "As the system" : rawValue.capitalized }
    var window: NSAppearance? { self == .system ? nil : NSAppearance(named: self == .dark ? .darkAqua : .aqua) }
    /// The main window is found by its name, because it is only made when it is needed.
    static func apply() {
        for window in NSApp.windows where window.frameAutosaveName == "CommandCentre" && window.appearance?.name != Settings.appearance.window?.name { window.appearance = Settings.appearance.window }
    }
}

func themed(_ dark: NSColor, _ light: NSColor) -> NSColor { NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light } }

/// Text, lines and panes: white on dark, nearly black on light. Faint text needs more of it there to stay readable.
func inkColor(_ strength: Double) -> NSColor {
    let strength = min(1, max(0, strength))
    return themed(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: strength), NSColor(srgbRed: 0.05, green: 0.07, blue: 0.11, alpha: Ink.onLight(strength)))
}
func ink(_ strength: Double) -> Color { Color(nsColor: inkColor(strength)) }
/// On the accent colour.
let onAccent = Color(nsColor: themed(.black, .white))
/// Something sunk in, such as a row of choices.
let well = Color(nsColor: themed(NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.3), NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.07)))
let backdrop = Color(nsColor: themed(NSColor(srgbRed: 0.016, green: 0.018, blue: 0.028, alpha: 1), NSColor(srgbRed: 0.955, green: 0.963, blue: 0.975, alpha: 1)))
/// Something that lies above the window.
let raised = Color(nsColor: themed(NSColor(srgbRed: 0.05, green: 0.065, blue: 0.09, alpha: 1), .white))

enum Ink {
    static func onLight(_ strength: Double) -> Double { strength < 0.4 ? strength : 0.6 + 0.4 * (strength - 0.4) / 0.6 }
    /// Darkened until text in it stands out from white, 8 to 1. Then it is still 4.5 to 1 on a tinted button in a pane.
    static func dark(_ color: SIMD3<Double>) -> SIMD3<Double> {
        func light(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        var color = color
        while 1.05 / (0.2126 * light(color.x) + 0.7152 * light(color.y) + 0.0722 * light(color.z) + 0.05) < 8 { color *= 0.97 }
        return color
    }
}
/// A bright colour as it is on dark, and a darker shade of it on light.
func readable(_ color: Color) -> Color {
    guard let bright = NSColor(color).usingColorSpace(.sRGB) else { return color }
    let dark = Ink.dark(SIMD3(Double(bright.redComponent), Double(bright.greenComponent), Double(bright.blueComponent)))
    return Color(nsColor: themed(bright, NSColor(srgbRed: dark.x, green: dark.y, blue: dark.z, alpha: 1)))
}

/// The interface follows the orb's colour.
var accent: Color { readable(OrbColor.tint(Settings.orbColor) == nil ? Color(red: 0.32, green: 0.88, blue: 1) : Phase.idle.color) }
let warning = readable(Color(red: 1, green: 0.45, blue: 0.5))

/// What glows needs the dark: in the light theme the orb and the map get a dark pane.
struct DarkStage: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        content.environment(\.colorScheme, .dark).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(red: 0.03, green: 0.035, blue: 0.05).opacity(scheme == .light ? 1 : 0), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

func appearanceCheck() {
    precondition(Ink.onLight(0.04) == 0.04 && Ink.onLight(1) == 1 && Ink.onLight(0.5) > 0.6)
    let dark = Ink.dark(SIMD3(0.32, 0.88, 1))
    precondition(dark.x < 0.32 && dark.z > dark.x && Ink.dark(SIMD3(0, 0, 0)) == SIMD3(0, 0, 0))
    func white(_ name: NSAppearance.Name) -> Double {
        var found = 0.0
        NSAppearance(named: name)!.performAsCurrentDrawingAppearance { found = Double(inkColor(1).usingColorSpace(.sRGB)!.redComponent) }
        return found
    }
    precondition(white(.darkAqua) == 1 && white(.accessibilityHighContrastDarkAqua) == 1 && white(.aqua) < 0.1)
    precondition(Appearance(rawValue: "nonsense") == nil && Appearance.system.window == nil && Appearance.dark.window?.name == .darkAqua)
}

extension Animation {
    static var glide: Animation { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .smooth(duration: 0.2) : .spring(duration: 0.5, bounce: 0.14) }
}

/// A soft pane of dark glass, lit from above.
struct Glass<Outline: InsettableShape>: ViewModifier {
    let shape: Outline
    var strength = 1.0
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        let strength = contrast == .increased ? strength * 1.6 : strength
        content
            .background(LinearGradient(colors: [ink(0.075 * strength), ink(0.03 * strength)], startPoint: .top, endPoint: .bottom), in: shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: contrast == .increased ? [ink(0.65)] : [ink(0.2 * strength), ink(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
                .allowsHitTesting(false))
    }
}

extension View {
    func glass(_ radius: CGFloat = 24) -> some View { modifier(Glass(shape: RoundedRectangle(cornerRadius: radius, style: .continuous))) }
}

/// An outline only for those who asked macOS for more contrast.
struct ContrastEdge: ViewModifier {
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    func body(content: Content) -> some View {
        content.overlay { if contrast == .increased { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(ink(0.5)).allowsHitTesting(false) } }
    }
}

/// Brightens under the pointer and gives a little when pressed.
struct SoftButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var isOver = false
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .brightness(isOver && isEnabled ? 0.12 : 0)
                .scaleEffect(reduceMotion ? 1 : configuration.isPressed ? 0.94 : isOver && isEnabled ? 1.03 : 1)
                .opacity(isEnabled ? 1 : 0.35)
                .animation(.spring(duration: 0.28, bounce: 0.3), value: isOver)
                .animation(.spring(duration: 0.2), value: configuration.isPressed)
                .onHover { isOver = $0 }
        }
    }
}

/// A small text button inside a settings row.
struct Chip: View {
    let title: String
    var color = accent
    var symbol: String?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).imageScale(.small).accessibilityHidden(true) }
                Text(title)
            }
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(color)
                .padding(.horizontal, 10).padding(.vertical, 4.5)
                .background(color.opacity(0.14), in: Capsule()).modifier(ContrastEdge(radius: 12))
        }
        .buttonStyle(SoftButton())
    }
}

/// A row of choices with a highlight that slides to the chosen one.
struct Segments<Value: Hashable>: View {
    let title: String
    let options: [(name: String, value: Value)]
    @Binding var selection: Value
    @Namespace private var space
    private var isTight: Bool { options.count > 5 } // then each gets the room its name needs, instead of the same

    var body: some View {
        HStack(spacing: isTight ? 0 : 2) {
            ForEach(options, id: \.value) { option in
                if isTight, option.value != options[0].value { Spacer(minLength: 0) }
                let isChosen = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.name)
                        .font(.system(size: 11.5, weight: isChosen ? .semibold : .regular))
                        .foregroundStyle(ink(isChosen ? 1 : 0.62))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .fixedSize(horizontal: isTight, vertical: false).padding(.horizontal, isTight ? 4.5 : 0)
                        .frame(maxWidth: isTight ? nil : .infinity).padding(.vertical, 6)
                        .background {
                            if isChosen {
                                Capsule().fill(accent.opacity(0.26))
                                    .overlay(Capsule().strokeBorder(accent.opacity(0.5), lineWidth: 0.75))
                                    .matchedGeometryEffect(id: "chosen", in: space)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(3)
        .background(well, in: Capsule()).modifier(ContrastEdge(radius: 15))
        .animation(.glide, value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// A text box that is only a faint well until it is used.
struct SoftField: View {
    let label: String // for VoiceOver
    let placeholder: String
    @Binding var text: String
    let alignment: TextAlignment
    @FocusState private var isFocused: Bool

    init(_ label: String, _ placeholder: String, _ text: Binding<String>, alignment: TextAlignment = .leading) {
        self.label = label
        self.placeholder = placeholder
        self._text = text
        self.alignment = alignment
    }

    var body: some View {
        TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(ink(0.45)))
            .textFieldStyle(.plain)
            .accessibilityLabel(label)
            .multilineTextAlignment(alignment)
            .focused($isFocused)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(ink(isFocused ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(accent.opacity(isFocused ? 0.6 : 0)).allowsHitTesting(false)).modifier(ContrastEdge(radius: 9))
            .animation(.smooth(duration: 0.25), value: isFocused)
    }
}

/// Black or nearly white, with the orb's light in it. The light moves when the assistant wakes or rests; constant motion would triple the CPU use.
struct Backdrop: View {
    let color: Color
    let isAwake: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isDrifting = isAwake && !reduceMotion
        GeometryReader { area in
            let size = area.size
            ZStack {
                backdrop
                glow(color.opacity(0.2), size.width * 0.75).position(x: size.width * (isDrifting ? 0.56 : 0.44), y: size.height * 0.4)
                glow(color.opacity(0.1), size.width * 0.6).position(x: size.width * (isDrifting ? 0.08 : 0.24), y: size.height * (isDrifting ? 1 : 0.86))
                glow(color.opacity(0.08), size.width * 0.5).position(x: size.width * (isDrifting ? 0.8 : 0.98), y: size.height * (isDrifting ? 0.02 : 0.16))
            }
        }
        .animation(.smooth(duration: 0.9), value: color)
        .animation(.smooth(duration: 5), value: isDrifting)
        .accessibilityHidden(true)
    }

    private func glow(_ color: Color, _ width: CGFloat) -> some View {
        RadialGradient(colors: [color, color.opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: width / 2)
            .frame(width: width, height: width)
    }
}

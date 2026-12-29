import SwiftUI

/// The interface follows the orb's colour.
var accent: Color { OrbColor.tint(Settings.orbColor) == nil ? Color(red: 0.32, green: 0.88, blue: 1) : Phase.idle.color }
let warning = Color(red: 1, green: 0.45, blue: 0.5)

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
            .background(LinearGradient(colors: [.white.opacity(0.075 * strength), .white.opacity(0.03 * strength)], startPoint: .top, endPoint: .bottom), in: shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: contrast == .increased ? [.white.opacity(0.65)] : [.white.opacity(0.2 * strength), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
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
        content.overlay { if contrast == .increased { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.5)).allowsHitTesting(false) } }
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
                        .foregroundStyle(.white.opacity(isChosen ? 1 : 0.62))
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
        .background(.black.opacity(0.3), in: Capsule()).modifier(ContrastEdge(radius: 15))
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
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .accessibilityLabel(label)
            .multilineTextAlignment(alignment)
            .focused($isFocused)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(.white.opacity(isFocused ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(accent.opacity(isFocused ? 0.6 : 0)).allowsHitTesting(false)).modifier(ContrastEdge(radius: 9))
            .animation(.smooth(duration: 0.25), value: isFocused)
    }
}

/// Black, with the orb's light in it. The light moves when the assistant wakes or rests; constant motion would triple the CPU use.
struct Backdrop: View {
    let color: Color
    let isAwake: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isDrifting = isAwake && !reduceMotion
        GeometryReader { area in
            let size = area.size
            ZStack {
                Color(red: 0.016, green: 0.018, blue: 0.028)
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

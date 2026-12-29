import SwiftUI

/// Where the pop-up window goes so that its orb lands on the chosen spot, with the words above or below.
struct OrbLayout: Equatable {
    static let width: CGFloat = 460, caption: CGFloat = 150
    var frame = CGRect.zero
    var orb: CGFloat = 0 // its diameter
    var shift: CGFloat = 0 // from the middle of the window, near the sides of the screen
    var captionAbove = false

    init() {}
    init(place: CGPoint, orb: CGFloat, in area: CGRect) {
        self.orb = orb
        let centre = CGPoint(x: area.minX + orb / 2 + place.x * max(0, area.width - orb),
                             y: area.minY + orb / 2 + place.y * max(0, area.height - orb))
        let left = max(area.minX, min(centre.x - Self.width / 2, area.maxX - Self.width))
        shift = centre.x - left - Self.width / 2
        captionAbove = centre.y - orb / 2 - area.minY < 120
        frame = CGRect(x: left, y: centre.y - orb / 2 - (captionAbove ? 0 : Self.caption), width: Self.width, height: orb + Self.caption)
    }

    /// The orb's centre when the window's corner is at `origin`.
    func centre(at origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + Self.width / 2 + shift, y: origin.y + (captionAbove ? 0 : Self.caption) + orb / 2)
    }

    static func place(of centre: CGPoint, orb: CGFloat, in area: CGRect) -> CGPoint {
        func fraction(_ value: CGFloat, _ start: CGFloat, _ length: CGFloat) -> CGFloat {
            length > orb ? max(0, min(1, (value - start - orb / 2) / (length - orb))) : 0.5
        }
        return CGPoint(x: fraction(centre.x, area.minX, area.width), y: fraction(centre.y, area.minY, area.height))
    }
}

enum OrbColor {
    static let presets = [("Violet", "8A5CFF"), ("Rose", "FF4F8B"), ("Crimson", "FF3040"), ("Emerald", "20E08A"), ("White", "FFFFFF")]

    static func color(_ hex: String) -> Color? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        return Color(red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    static func hex(_ color: Color) -> String {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return "" }
        let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { Int((max(0, min(1, $0)) * 255).rounded()) }
        return String(format: "%02X%02X%02X", parts[0], parts[1], parts[2])
    }

    /// Light for the shader. Only hue and saturation count: a dark choice would make the orb invisible.
    static func tint(_ hex: String) -> SIMD3<Float>? {
        guard hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        let linear = SIMD3(Float(value >> 16), Float(value >> 8 & 255), Float(value & 255)) / 255
        let light = SIMD3(pow(linear.x, 2.2), pow(linear.y, 2.2), pow(linear.z, 2.2))
        return light.max() > 0.0001 ? light / light.max() * 0.95 : [0.95, 0.95, 0.95]
    }
}

/// Follows the mouse. A SwiftUI gesture would let the drag move the window as well.
private struct DragArea: NSViewRepresentable {
    let onDrag: (CGPoint) -> Void
    let onNudge: (Double, Double) -> Void

    final class View: NSView {
        var onDrag: (CGPoint) -> Void = { _ in }
        var onNudge: (Double, Double) -> Void = { _, _ in }
        override var isFlipped: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) {
            switch event.specialKey {
            case .leftArrow: onNudge(-0.02, 0)
            case .rightArrow: onNudge(0.02, 0)
            case .upArrow: onNudge(0, 0.02)
            case .downArrow: onNudge(0, -0.02)
            default: super.keyDown(with: event)
            }
        }
        override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); onDrag(convert(event.locationInWindow, from: nil)) }
        override func mouseDragged(with event: NSEvent) { onDrag(convert(event.locationInWindow, from: nil)) }
    }

    func makeNSView(context: Context) -> View { View() }
    func updateNSView(_ view: View, context: Context) { (view.onDrag, view.onNudge) = (onDrag, onNudge) }
}

/// Size, colour and position of the pop-up orb.
struct OrbSettings: View {
    let preview: () -> Void
    @AppStorage("orbColor") private var hex = Settings.orbColor
    @AppStorage("appearance") private var look = Settings.appearance
    @AppStorage("orbX") private var x = Double(Settings.orbPlace.x)
    @AppStorage("orbY") private var y = Double(Settings.orbPlace.y)

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Appearance").accessibilityHidden(true)
            Segments(title: "Appearance", options: Appearance.allCases.map { ($0.title, $0) }, selection: $look).id("Appearance")
            HStack(spacing: 4) {
                Text("Colour").fixedSize().accessibilityHidden(true)
                Spacer(minLength: 4)
                swatch("Original", "", Color(red: 0.1, green: 0.5, blue: 0.95))
                ForEach(OrbColor.presets, id: \.1) { swatch($0.0, $0.1, OrbColor.color($0.1) ?? .white) }
                ColorPicker("Custom orb colour", selection: Binding { OrbColor.color(hex) ?? accent } set: { hex = OrbColor.hex($0) }, supportsOpacity: false)
                    .labelsHidden()
            }
            HStack {
                Text("Position")
                Spacer()
                Chip(title: "Reset") {
                    ["orbX", "orbY"].forEach(Settings.store.removeObject)
                    preview()
                }
            }
            pad
            Text("Drag the dot or use the arrow keys. You can also drag the orb itself when it pops up.")
                .font(.system(size: 11)).foregroundStyle(ink(0.6))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func swatch(_ name: String, _ value: String, _ color: Color) -> some View {
        Button { hex = value } label: {
            Circle().fill(color).frame(width: 15, height: 15)
                .padding(2.5)
                .overlay(Circle().stroke(ink(1), lineWidth: 1.5).opacity(hex == value ? 1 : 0))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel("\(name) orb colour")
        .accessibilityAddTraits(hex == value ? .isSelected : [])
    }

    /// A small screen with a dot for the orb.
    private var pad: some View {
        GeometryReader { area in
            let dot: CGFloat = 20, width = area.size.width - dot, height = area.size.height - dot
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(well)
                RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ink(0.1))
                Circle().fill(Phase.idle.color).frame(width: dot, height: dot)
                    .shadow(color: Phase.idle.color, radius: 7)
                    .offset(x: x * width, y: (1 - y) * height)
            }
            .overlay {
                DragArea { point in
                    place(max(0, min(1, (point.x - dot / 2) / width)), 1 - max(0, min(1, (point.y - dot / 2) / height)))
                } onNudge: { place(max(0, min(1, x + $0)), max(0, min(1, y + $1))) }
            }
        }
        .frame(height: 146)
        .accessibilityElement()
        .accessibilityLabel("Orb position")
        .accessibilityValue("\(Int(x * 100)) percent across, \(Int(y * 100)) percent up")
        .accessibilityAction(named: "Top left") { place(0, 1) }
        .accessibilityAction(named: "Top right") { place(1, 1) }
        .accessibilityAction(named: "Bottom left") { place(0, 0) }
        .accessibilityAction(named: "Bottom right") { place(1, 0) }
    }

    private func place(_ newX: Double, _ newY: Double) {
        (x, y) = (newX, newY)
        preview()
    }
}

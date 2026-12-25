import SwiftUI

/// Text that arrives a word at a time, each one fading into focus while the lines glide to make room.
struct FlowingText: View {
    let text: String
    var size: CGFloat = 15
    var maxHeight: CGFloat = 92
    @State private var shown = 0
    @State private var height: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        CenteredFlow {
            ForEach(Array(words.prefix(shown).enumerated()), id: \.offset) { _, word in
                Text(word)
                    .font(.system(size: size, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.opacity)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(FocusIn()))
            }
        }
        .animation(.smooth(duration: 0.55), value: shown)
        .animation(.smooth(duration: 0.35), value: text)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { new in
            withAnimation(.smooth(duration: 0.5)) { height = new }
        }
        // Long replies scroll up and fade out at the top.
        .frame(height: min(height, maxHeight), alignment: .bottom)
        .mask {
            LinearGradient(stops: [.init(color: height > maxHeight ? .clear : .white, location: 0), .init(color: .white, location: 0.35)],
                           startPoint: .top, endPoint: .bottom)
                .padding(.horizontal, -12).padding(.bottom, -12).padding(.top, height > maxHeight ? 0 : -12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .task(id: text) {
            shown = min(shown, words.count)
            while shown < words.count, !Task.isCancelled {
                shown += 1
                try? await Task.sleep(for: .milliseconds(65))
            }
        }
    }
}

private struct FocusIn: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .opacity(phase.isIdentity ? 1 : 0)
            .blur(radius: phase.isIdentity ? 0 : 7)
            .offset(y: phase == .willAppear ? 7 : 0)
    }
}

private struct CenteredFlow: Layout {
    var maxWidth: CGFloat = 360
    var gap: CGFloat = 4.5
    var lineGap: CGFloat = 4

    private func rows(_ subviews: Subviews, _ width: CGFloat) -> [(items: [(Subviews.Element, CGSize)], size: CGSize)] {
        var rows: [(items: [(Subviews.Element, CGSize)], size: CGSize)] = []
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if let last = rows.indices.last, rows[last].size.width + gap + size.width <= width {
                rows[last].items.append((view, size))
                rows[last].size.width += gap + size.width
                rows[last].size.height = max(rows[last].size.height, size.height)
            } else {
                rows.append(([(view, size)], size))
            }
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(subviews, min(proposal.width ?? maxWidth, maxWidth))
        return CGSize(width: rows.map(\.size.width).max() ?? 0,
                      height: rows.map(\.size.height).reduce(0, +) + lineGap * CGFloat(max(rows.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, bounds.width + 0.5) {
            var x = bounds.midX - row.size.width / 2
            for (view, size) in row.items {
                view.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
                x += size.width + gap
            }
            y += row.size.height + lineGap
        }
    }
}

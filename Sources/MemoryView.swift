import SwiftUI

/// Everything it remembers, as a constellation. Click a note to read it and see what it is linked to.
struct MemoryView: View {
    @ObservedObject var state: OrbState
    @State private var chosen: String?
    @State private var map = NoteMap()
    @AppStorage("orbColor") private var orbColor = Settings.orbColor

    private var note: Note? { state.notes.first { $0.id == chosen } }

    var body: some View {
        VStack(spacing: 12) {
            if state.notes.isEmpty {
                Spacer()
                Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 34, weight: .light)).foregroundStyle(accent)
                Text("Nothing to remember yet").font(.system(size: 19, weight: .light, design: .rounded))
                Text("Tell me something worth keeping, like “my dog is called Rex” or “the tax files are in Documents”.")
                    .font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center).frame(maxWidth: 320)
                Spacer()
            } else {
                graph
                if let note { card(note).transition(.opacity.combined(with: .offset(y: 14))) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 14)
        .animation(.glide, value: chosen)
        .onAppear { state.notes = Memory.all() }
        .task(id: state.notes) {
            let new = await Task.detached { [notes = state.notes] in NoteMap(notes) }.value
            if Task.isCancelled { return }
            withAnimation(map.places.isEmpty ? nil : .glide) { map = new }
        }
    }

    private var graph: some View {
        GeometryReader { area in
            let near = Set(map.edges.flatMap { $0.0 == chosen ? [$0.1] : $0.1 == chosen ? [$0.0] : [] })
            let at = { (id: String) -> CGPoint in
                let p = map.places[id] ?? CGPoint(x: 0.5, y: 0.5)
                return CGPoint(x: 55 + p.x * (area.size.width - 110), y: 26 + p.y * (area.size.height - 62))
            }
            let named = names(at: at, near: near)
            let scale = min(1, max(0.3, (area.size.width * area.size.height / CGFloat(max(1, state.notes.count)) / 5000).squareRoot()))
            ZStack {
                ForEach(Array(map.edges.enumerated()), id: \.offset) { _, edge in
                    let isLit = edge.0 == chosen || edge.1 == chosen
                    Line(from: at(edge.0), to: at(edge.1)).stroke(accent.opacity(isLit ? 0.8 : 0.22), lineWidth: isLit ? 1.4 : 0.8)
                }
                ForEach(state.notes.filter { map.places[$0.id] != nil }) { note in
                    let isFaded = chosen != nil && chosen != note.id && !near.contains(note.id)
                    Button { chosen = chosen == note.id ? nil : note.id } label: { 
                        dot(note, isChosen: chosen == note.id, isNamed: named.contains(note.id), scale: scale)
                    }
                    .help(note.name)
                        .buttonStyle(SoftButton())
                        .opacity(isFaded ? 0.35 : 1)
                        .zIndex(named.contains(note.id) ? 1 : 0)
                        .position(x: at(note.id).x, y: at(note.id).y + 9)
                        .accessibilityLabel(note.name)
                        .accessibilityAddTraits(chosen == note.id ? .isSelected : [])
                }
            }
        }
    }

    /// The names that fit without covering each other: the chosen note, then those linked to it, then the best connected.
    private func names(at: (String) -> CGPoint, near: Set<String>) -> Set<String> {
        func order(_ id: String) -> Int { id == chosen ? -2 : near.contains(id) ? -1 : map.rank[id, default: 0] }
        var taken: [CGRect] = [], shown = Set<String>()
        for note in state.notes.sorted(by: { order($0.id) < order($1.id) }) {
            let width = min(100, CGFloat(note.name.count) * 6.2 + 8), centre = at(note.id)
            let label = CGRect(x: centre.x - width / 2, y: centre.y + 10, width: width, height: 16)
            if note.id == chosen || !taken.contains(where: label.intersects) {
                taken.append(label)
                shown.insert(note.id)
            }
        }
        return shown
    }

    private func dot(_ note: Note, isChosen: Bool, isNamed: Bool, scale: CGFloat) -> some View {
        let size = scale * min(22, 9 + 2.5 * CGFloat(map.degree[note.id, default: 0]))
        return VStack(spacing: 4) {
            Circle().fill(isChosen ? .white : accent).frame(width: size, height: size)
                .shadow(color: accent.opacity(0.9), radius: isChosen ? 12 : 6)
                .frame(height: 22)
            Text(note.id == "me" ? "You" : note.name)
                .font(.system(size: 10.5, weight: isChosen ? .semibold : .regular)).foregroundStyle(.white.opacity(0.85))
                .lineLimit(1).frame(maxWidth: 100)
                .opacity(isNamed ? 1 : 0)
        }
    }

    private func card(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(note.id == "me" ? "You" : note.name).font(.system(size: 14, weight: .semibold, design: .rounded)).lineLimit(1)
                Text(note.also.joined(separator: ", ")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                Spacer(minLength: 4)
                Chip(title: "Forget", color: warning) {
                    chosen = nil
                    Memory.forget(note.name)
                    state.notes = Memory.all()
                }
                .help("Moves this note to the Trash")
            }
            ScrollView {
                Text(note.facts.replacing("[[", with: "").replacing("]]", with: ""))
                    .font(.system(size: 12.5)).lineSpacing(2.5).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 96).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: 540)
        .glass(18)
    }
}

/// A line whose ends glide when the notes move.
private struct Line: Shape {
    var from: CGPoint, to: CGPoint
    var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
        get { .init(from.animatableData, to.animatableData) }
        set { (from.animatableData, to.animatableData) = (newValue.first, newValue.second) }
    }
    func path(in rect: CGRect) -> Path { Path { $0.move(to: from); $0.addLine(to: to) } }
}

/// Where each note goes on the map. Worked out once whenever the notes change.
struct NoteMap {
    var edges: [(String, String)] = []
    var places: [String: CGPoint] = [:]
    var degree: [String: Int] = [:] // how many links each note has
    var rank: [String: Int] = [:] // 0 is the best connected

    init() {}
    init(_ notes: [Note]) {
        edges = Self.edges(notes)
        for (a, b) in edges {
            degree[a, default: 0] += 1
            degree[b, default: 0] += 1
        }
        let order = notes.map(\.id).sorted { (degree[$0] ?? 0, $1) > (degree[$1] ?? 0, $0) }
        rank = Dictionary(order.enumerated().map { ($1, $0) }) { first, _ in first }
        places = Self.places(notes, edges)
    }

    static func edges(_ notes: [Note]) -> [(String, String)] {
        var owner: [String: String] = [:]
        for note in notes { for word in note.also { owner[word.lowercased()] = note.id } }
        for note in notes { owner[note.id] = note.id }
        var seen = Set<[String]>()
        return notes.flatMap { note in
            note.links.compactMap { link in
                guard let other = owner[link], other != note.id, seen.insert([note.id, other].sorted()).inserted else { return nil }
                return (note.id, other)
            }
        }
    }

    /// Notes push each other apart and links pull them together. Always gives the same picture for the same notes.
    static func places(_ notes: [Note], _ edges: [(String, String)]) -> [String: CGPoint] {
        guard notes.count > 1 else { return notes.isEmpty ? [:] : [notes[0].id: CGPoint(x: 0.5, y: 0.5)] }
        let index = Dictionary(notes.enumerated().map { ($1.id, $0) }) { first, _ in first }
        let links = edges.compactMap { a, b in index[a].flatMap { a in index[b].map { (a, $0) } } }
        var p = notes.indices.map { i in // a sunflower spiral, with room for everyone
            let r = Double(i + 1).squareRoot(), a = Double(i) * 2.39996
            return SIMD2(cos(a) * r, sin(a) * r)
        }
        // shortcut: every pair is compared, which is instant up to a few hundred notes; use a grid beyond that.
        for step in 0..<(notes.count > 150 ? 60 : 200) {
            var push = p.map { $0 * -0.03 } // a little gravity
            for i in p.indices {
                for j in 0..<i {
                    let d = p[i] - p[j], force = d / max(0.05, (d * d).sum()) * 0.9
                    push[i] += force
                    push[j] -= force
                }
            }
            for (a, b) in links {
                let pull = (p[b] - p[a]) * 0.12
                push[a] += pull
                push[b] -= pull
            }
            let heat = 0.6 * (1 - Double(step) / 220)
            for i in p.indices { p[i] += push[i] * min(1, heat / max(0.001, (push[i] * push[i]).sum().squareRoot())) }
        }
        let low = p.reduce(p[0]) { pointwiseMin($0, $1) }, high = p.reduce(p[0]) { pointwiseMax($0, $1) }, size = pointwiseMax(high - low, SIMD2(0.001, 0.001))
        return Dictionary(zip(notes, p).map { ($0.id, CGPoint(x: ($1.x - low.x) / size.x, y: ($1.y - low.y) / size.y)) }) { first, _ in first }
    }
}

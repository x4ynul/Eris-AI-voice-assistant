import MetalKit
import SwiftUI

/// Where everything is in the 3D memory: Eris in the middle, a hub for each kind around it, the notes around their hub, and what belongs to a project around that. The same as in windows/brainview.py.
struct BrainMap {
    struct Point { let id: String; let note: Note?; let kind: Kind?; let parent: Int?; let place: SIMD3<Double>; let size: Double; let strength: Double; var grant: Grant?
        var isHub: Bool { note == nil && grant == nil }
        var title: String { note.map { $0.id == "me" ? "You" : $0.name } ?? grant?.name ?? kind.map { $0.title + "s" } ?? "Permissions" }
    }
    struct Edge { let from, to: Int; let isLink: Bool } // or a branch, from a point to its parent
    var points: [Point] = []
    var edges: [Edge] = []
    var index: [String: Int] = [:]

    static let turn = 2.399963 // the golden angle, which spreads points evenly
    static func hub(_ kind: Kind) -> String { "\u{0}" + kind.rawValue } // no note can be called that

    /// What the user allowed for longer hangs here as well. It is only shown: no note can become a permission.
    static let permissions = "\u{0}permissions"
    static func spot(_ grant: Grant) -> String { "\u{0}permission " + grant.id }
    static let permissionLight = SIMD3<Float>(0.78, 0.92, 0.96)

    init() {}
    init(_ notes: [Note], _ grants: [Grant] = [], strength: (Note) -> Double = { _ in 1 }) {
        func add(_ id: String, _ note: Note?, _ kind: Kind?, _ parent: Int?, _ place: SIMD3<Double>, _ size: Double, _ strength: Double = 1) {
            index[id] = points.count
            if let parent { edges.append(Edge(from: parent, to: points.count, isLink: false)) }
            points.append(Point(id: id, note: note, kind: kind, parent: parent, place: place, size: size, strength: strength))
        }
        let links = NoteMap.edges(notes)
        var degree: [String: Int] = [:]
        for (a, b) in links { degree[a, default: 0] += 1; degree[b, default: 0] += 1 }
        let size = { (note: Note) in min(0.1, 0.045 + 0.011 * Double(degree[note.id, default: 0])) }
        let inOrder = notes.sorted { ($0.created ?? 0, $0.id) < ($1.created ?? 0, $1.id) } // so that a new note doesn't move the older ones much
        var projects: [String: Note] = [:]
        for note in inOrder where note.kind == .project { for name in [note.name] + note.also { projects[name.lowercased()] = projects[name.lowercased()] ?? note } }
        func home(_ note: Note) -> Note? { note.kind == .project ? nil : projects[note.project.lowercased()] }

        add("", nil, nil, nil, .zero, 0.3)
        let most = max(1, Kind.allCases.map { kind in inOrder.count { $0.kind == kind && home($0) == nil } }.max() ?? 1)
        for (i, kind) in Kind.allCases.enumerated() {
            let up = 0.8 - 0.4 * Double(i), around = Double(i) * Self.turn
            let way = SIMD3(cos(around) * (1 - up * up).squareRoot(), up, sin(around) * (1 - up * up).squareRoot())
            add(Self.hub(kind), nil, kind, 0, way * 1.05, 0.12)
            let hub = points.count - 1, own = inOrder.filter { $0.kind == kind && home($0) == nil }
            let (right, over) = Self.sides(of: way), spread = min(1.05, 0.3 * Double(own.count).squareRoot()), depth = min(1, Double(most) / 40)
            for (k, note) in own.enumerated() {
                let tilt = own.count == 1 ? 0.12 : spread * ((Double(k) + 0.5) / Double(own.count)).squareRoot(), at = Double(k) * Self.turn
                let out = way * cos(tilt) + (right * cos(at) + over * sin(at)) * sin(tilt)
                add(note.id, note, kind, hub, out * (1.85 + Double(k * 7 % 5) * (0.1 + 0.08 * depth)), size(note), strength(note))
            }
        }
        var count: [String: Int] = [:]
        for note in inOrder {
            guard let project = home(note), let parent = index[project.id] else { continue }
            let k = Double(count[project.id, default: 0]), out = points[parent].place / Self.length(points[parent].place), (right, over) = Self.sides(of: out)
            count[project.id, default: 0] += 1
            let far = 0.3 + 0.05 * k.squareRoot()
            add(note.id, note, note.kind, parent, points[parent].place + (right * cos(k * Self.turn) + over * sin(k * Self.turn)) * far + out * (0.16 + 0.03 * k.squareRoot()), size(note) * 0.85, strength(note))
        }
        for (a, b) in links {
            guard let a = index[a], let b = index[b], points[a].parent != b, points[b].parent != a else { continue }
            edges.append(Edge(from: a, to: b, isLink: true))
        }
        let down = SIMD3(0.0, -1, 0), (right, over) = Self.sides(of: down)
        add(Self.permissions, nil, nil, 0, down * 1.05, 0.12)
        let hub = points.count - 1
        for (k, grant) in grants.enumerated() {
            let tilt = min(1.05, 0.3 * Double(grants.count).squareRoot()) * ((Double(k) + 0.5) / Double(grants.count)).squareRoot(), at = Double(k) * Self.turn
            add(Self.spot(grant), nil, nil, hub, (down * cos(tilt) + (right * cos(at) + over * sin(at)) * sin(tilt)) * 1.6, 0.055)
            points[points.count - 1].grant = grant
        }
    }

    static func length(_ p: SIMD3<Double>) -> Double { max(1e-9, (p * p).sum().squareRoot()) }
    private static func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> { SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
    private static func sides(of way: SIMD3<Double>) -> (SIMD3<Double>, SIMD3<Double>) {
        let right = cross(way, abs(way.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)), unit = right / length(right)
        return (unit, cross(unit, way))
    }
}

/// From where the memory is seen. Everything glides to where it should be.
final class BrainCamera {
    private(set) var far = 5.6 // from where all of it is seen
    var isBusy: Bool { now - touched < 1.5 } // smooth while something moves
    var yaw = 0.5, pitch = -0.25, distance = 8.5, target = SIMD3<Double>.zero
    private var goal = (yaw: 0.5, pitch: -0.25, distance: 5.6, target: SIMD3<Double>.zero)
    private var last: Double?, touched = -100.0, now = 0.0
    private(set) var places: [String: SIMD3<Double>] = [:]
    fileprivate(set) var hits: [(id: String, at: CGPoint, size: Double, depth: Double)] = []
    var hovered: String?

    func touch() { touched = now }
    func turn(_ x: Double, _ y: Double) {
        goal.yaw += x
        goal.pitch = min(1.45, max(-1.45, goal.pitch + y))
        touch()
    }
    func zoom(_ by: Double) { goal.distance = min(10, max(1.1, goal.distance * by)); touch() }
    func fit(_ map: BrainMap) {
        let old = far
        far = min(8, max(5, 3.3 * (map.points.map { BrainMap.length($0.place) }.max() ?? 0)))
        if goal.distance == old { goal.distance = far } // unless the user came closer
    }
    func reset() { (goal.distance, goal.target) = (far, .zero); touch() }

    /// Flies to a point and turns it to the front.
    func look(at place: SIMD3<Double>) {
        let flat = (place.x * place.x + place.z * place.z).squareRoot(), yaw = atan2(place.x, -place.z) + 0.35
        goal.yaw = yaw + 2 * .pi * ((goal.yaw - yaw) / (2 * .pi)).rounded() // the short way round
        goal.pitch = max(-1.2, min(1.2, -atan2(place.y, flat) * 0.7))
        (goal.target, goal.distance) = (place * 0.8, 2.7)
        touch()
    }

    func step(to time: Double, _ map: BrainMap, isStill: Bool, isFree: Bool) {
        now = time
        let past = min(0.1, max(0, time - (last ?? time)))
        last = time
        if isFree, !isStill, time - touched > 3 { goal.yaw += past * 0.07 } // nobody holds it: it turns by itself
        let near = isStill ? 1 : 1 - exp(-past * 5)
        yaw += (goal.yaw - yaw) * near
        pitch += (goal.pitch - pitch) * near
        distance += (goal.distance - distance) * near
        target += (goal.target - target) * near
        var new: [String: SIMD3<Double>] = [:]
        for point in map.points { // a new note grows out of its parent
            let from = places[point.id] ?? point.parent.flatMap { new[map.points[$0].id] } ?? point.place
            new[point.id] = from + (point.place - from) * near
        }
        places = new
    }

    /// x and y from the middle, in units of the focal length, and the distance to the eye.
    func seen(_ p: SIMD3<Double>) -> SIMD3<Double> {
        let q = p - target, (c, s) = (cos(yaw), sin(yaw)), (cp, sp) = (cos(pitch), sin(pitch))
        let x = q.x * c + q.z * s, z = q.z * c - q.x * s
        let depth = z * cp + q.y * sp + distance
        return SIMD3(x / max(0.05, depth), -(q.y * cp - z * sp) / max(0.05, depth), depth)
    }

    /// What is under the pointer, the nearest to the eye first, or else what is just beside it.
    func hit(_ at: CGPoint) -> String? {
        let near = hits.map { (id: $0.id, depth: $0.depth, size: $0.size, gap: hypot($0.at.x - at.x, $0.at.y - at.y)) }
        return near.filter { $0.gap <= $0.size }.min { $0.depth < $1.depth }?.id ?? near.filter { $0.gap < max(13, $0.size + 5) }.min { $0.gap - $0.size < $1.gap - $1.size }?.id
    }
}

extension Kind {
    var light: SIMD3<Float> {
        switch self {
        case .fact: SIMD3(0.30, 0.66, 1)
        case .preference: SIMD3(1, 0.42, 0.62)
        case .project: SIMD3(0.36, 0.95, 0.52)
        case .howto: SIMD3(1, 0.78, 0.36)
        case .event: SIMD3(0.68, 0.52, 1)
        }
    }
    var color: Color { Color(red: Double(light.x), green: Double(light.y), blue: Double(light.z)) }
}

/// The memory in 3D. Drag to turn it, scroll or pinch to come closer, click a note to fly there.
struct BrainView: NSViewRepresentable {
    let notes: [Note]
    let grants: [Grant]
    let fitting: Set<String>? // what a search leaves over, or nil for all
    @Binding var chosen: String?
    @Binding var kind: Kind?
    @Environment(\.accessibilityReduceMotion) private var isStill

    func makeNSView(context: Context) -> BrainStage { BrainStage() }
    func updateNSView(_ view: BrainStage, context: Context) {
        view.onClick = { id in
            if id == nil || id == "" { (chosen, kind) = (nil, nil); return }
            if let hub = Kind.allCases.first(where: { BrainMap.hub($0) == id }) { (chosen, kind) = (nil, kind == hub ? nil : hub); return }
            chosen = chosen == id ? nil : id
        }
        view.show(notes, grants, BrainPicture(fitting: fitting, chosen: chosen, kind: kind), isStill: isStill)
    }
}

/// One moment of it, as simple shapes for the graphics chip and names to put over them.
struct BrainPicture {
    /// Matches Shape in brainShader.
    struct Shape { var ends, from, to, look: SIMD4<Float> }
    struct Name { let id, text: String; let isStrong, isPrivate: Bool; let at: CGPoint; let scale, light: Double } // at: the middle of its upper edge
    private var crowd: Double { min(1, (150 / Double(max(1, map.points.count))).squareRoot()) } // so that many lights don't burn out to white
    private struct Spot { var at: CGPoint; var depth, size, light: Double; var color: SIMD3<Float> }

    var map = BrainMap()
    var fitting: Set<String>?
    var chosen: String?
    var kind: Kind?
    var time = 0.0, size = CGSize.zero
    private(set) var shapes: [Shape] = []
    private(set) var names: [Name] = []

    init(fitting: Set<String>? = nil, chosen: String? = nil, kind: Kind? = nil) { (self.fitting, self.chosen, self.kind) = (fitting, chosen, kind) }

    mutating func compose(_ camera: BrainCamera, measure: (Name) -> CGSize) {
        (shapes, names) = ([], [])
        let focus = min(size.width, size.height * 1.25) * 1.12, middle = CGPoint(x: size.width / 2, y: size.height / 2), accent = OrbColor.tint(Settings.orbColor).map { $0 * 0.7 + 0.3 } ?? SIMD3(0.32, 0.88, 1) // as in Style.swift
        shapes.append(Shape(ends: .zero, from: SIMD4(accent, 1), to: SIMD4(Float(camera.yaw), Float(camera.pitch), 0, 0), look: SIMD4(3, 0, 0, 0))) // the matrix behind it
        let lit = Set(map.edges.flatMap { map.points[$0.from].id == chosen ? [$0.to] : map.points[$0.to].id == chosen ? [$0.from] : [] })
        let spots = map.points.enumerated().map { i, point -> Spot in
            let p = camera.seen(camera.places[point.id] ?? point.place)
            let fog = min(1, max(0.12, 1.25 - (p.z - camera.distance + 2) * 0.22)) * min(1, max(0, (p.z - 0.25) * 2.5)) // far ones are dim, and those at the eye are gone
            var light = fog * (0.65 + 0.35 * point.strength)
            if let note = point.note {
                if let fitting { light *= fitting.contains(note.id) ? 1.15 : 0.13 } else if chosen != nil, chosen != note.id, !lit.contains(i) { light *= 0.35 }
            } else if point.grant != nil {
                if fitting != nil { light *= 0.13 } else if chosen != nil, chosen != point.id, !lit.contains(i) { light *= 0.35 }
            } else if i > 0, let kind, point.kind != kind { light *= 0.25 }
            if point.id == chosen { light = 1.3 }
            return Spot(at: CGPoint(x: middle.x + p.x * focus, y: middle.y + p.y * focus), depth: p.z, size: point.size * focus / max(0.3, p.z), light: light, color: point.kind?.light ?? (i == 0 ? accent : BrainMap.permissionLight))
        }
        rays(from: spots[0])
        for (n, edge) in map.edges.enumerated() { line(n, edge, spots[edge.from], spots[edge.to]) }
        for i in spots.indices.sorted(by: { spots[$0].depth > spots[$1].depth }) where spots[i].light > 0.01 {
            if i == 0 { core(spots[0], camera, focus: focus, middle: middle) } else { node(map.points[i], spots[i], isHovered: camera.hovered == map.points[i].id) }
        }
        name(spots, lit, hovered: camera.hovered, measure: measure)
        camera.hits = spots.indices.filter { spots[$0].light > 0.05 }.map { (map.points[$0].id, spots[$0].at, spots[$0].size, spots[$0].depth) }
    }

    private mutating func add(_ kind: Float, _ a: CGPoint, _ b: CGPoint, _ from: SIMD3<Float>, _ light: Double, _ to: SIMD3<Float>, _ end: Double, _ size: Double, _ width: Double = 0, seed: Double = 0) {
        shapes.append(Shape(ends: SIMD4(Float(a.x), Float(a.y), Float(b.x), Float(b.y)), from: SIMD4(from, Float(min(1, light))), to: SIMD4(to, Float(min(1, end))), look: SIMD4(kind, Float(size), Float(width), Float(seed))))
    }
    private mutating func glow(_ at: CGPoint, _ radius: Double, _ color: SIMD3<Float>, _ light: Double) { if light > 0.004 { add(0, at, at, color, light, color, 0, radius) } }
    /// A ball of plasma and data. rank: 0 for a note, 1 for a hub, 2 for the chosen note, 3 for Eris itself.
    private mutating func cell(_ at: CGPoint, _ radius: Double, _ color: SIMD3<Float>, _ light: Double, rank: Double, seed: Double) { add(1, at, at, color, light, color, 0, radius, rank, seed: seed) }
    private mutating func stroke(_ a: CGPoint, _ b: CGPoint, _ from: SIMD3<Float>, _ light: Double, _ to: SIMD3<Float>, _ end: Double, width: Double, bow: Double = 0, seed: Double = 0) { add(2, a, b, from, light, to, end, bow, width, seed: seed) }

    private mutating func line(_ n: Int, _ edge: BrainMap.Edge, _ a: Spot, _ b: Spot) {
        let isLit = chosen != nil && (map.points[edge.from].id == chosen || map.points[edge.to].id == chosen)
        let light = min(a.light, b.light) * (isLit ? 0.95 : edge.from == 0 ? 0.6 : edge.isLink ? 0.5 : 0.3) * (isLit || edge.from == 0 ? 1 : crowd), width = edge.from == 0 ? 1.6 : isLit ? 1.5 : 0.8
        if light < 0.015 { return }
        let long = hypot(b.at.x - a.at.x, b.at.y - a.at.y), seed = Double(n * 37 % 101) + 1, bow = edge.from == 0 ? 0 : long * (Double(n * 13 % 9) - 4) * 0.028 // like a nerve, not like a ruler
        stroke(a.at, b.at, a.color, light, b.color, light, width: width, bow: bow, seed: seed)
        // A thought that travels along it.
        let speed = 0.16 + Double(n * 7 % 10) * 0.018, way = (time * speed + Double(n) * 0.618).truncatingRemainder(dividingBy: 1)
        let near = max(0.05, a.depth), far = max(0.05, b.depth), depth = 1 / ((1 - way) / near + way / far), along = way * depth / far // even in space, not on the screen
        let side = bow * (1 - (2 * along - 1) * (2 * along - 1)) / max(1, long), way2 = CGVector(dx: b.at.x - a.at.x, dy: b.at.y - a.at.y)
        glow(CGPoint(x: a.at.x + way2.dx * along - way2.dy * side, y: a.at.y + way2.dy * along + way2.dx * side), (edge.from == 0 ? 24 : 15) / max(1, depth) + 1.5, a.color * 0.4 + 0.6, min(1, light * 1.7) * sin(way * .pi))
    }

    private mutating func node(_ point: BrainMap.Point, _ spot: Spot, isHovered: Bool) {
        let isChosen = point.id == chosen, r = max(2, spot.size) * (isHovered ? 1.22 : 1), rank = isChosen ? 2.0 : point.isHub ? 1 : 0
        cell(spot.at, r, spot.color, spot.light * (rank == 0 ? 0.4 + 0.6 * crowd : 1), rank: rank, seed: abs(point.place.x * 7.3 + point.place.y * 3.1 + point.place.z * 5.7).truncatingRemainder(dividingBy: 1) * 40)
    }

    /// Eris itself: a small sun with rings that tumble around it.
    private mutating func core(_ spot: Spot, _ camera: BrainCamera, focus: Double, middle: CGPoint) {
        let r = spot.size * (1 + 0.03 * sin(time * 1.3)), light = min(1, max(0.25, spot.light))
        glow(spot.at, r * 4.2, spot.color, 0.4 * light)
        for i in 0..<3 {
            let tilt = 0.5 + Double(i) * 1.05 + time * 0.13 * (i == 1 ? -1 : 1), lean = Double(i) * 2.1 + time * 0.09, far = 0.43 + 0.075 * Double(i)
            var last: CGPoint?
            for step in 0...96 { // light runs around each ring
                let a = Double(step) / 96 * 2 * .pi, x = cos(a), y = sin(a) * cos(tilt), z = sin(a) * sin(tilt)
                let p = camera.seen(SIMD3(x * cos(lean) + z * sin(lean), y, z * cos(lean) - x * sin(lean)) * far), at = CGPoint(x: middle.x + p.x * focus, y: middle.y + p.y * focus)
                let run = pow(0.5 + 0.5 * cos(a - time * (0.9 + 0.3 * Double(i)) * (i == 1 ? -1 : 1)), 5)
                if let last, i != 1 || step % 3 != 0 { stroke(last, at, spot.color * 0.7 + 0.3, (0.1 + 0.75 * run) * light, spot.color * 0.7 + 0.3, (0.1 + 0.75 * run) * light, width: 0.8 + 0.9 * run) }
                last = at
            }
        }
        cell(spot.at, r, spot.color, light, rank: 3, seed: 1)
    }

    /// Light that streams out of the middle.
    private mutating func rays(from spot: Spot) {
        for i in 0..<44 {
            let a = Double(i) * BrainMap.turn + time * 0.012, wave = 0.5 + 0.5 * sin(time * (0.25 + Double(i % 7) * 0.06) + Double(i) * 1.7)
            let long = spot.size * (3 + 6.5 * Double(i * 13 % 17) / 17) * (0.8 + 0.2 * wave)
            stroke(spot.at, CGPoint(x: spot.at.x + cos(a) * long, y: spot.at.y + sin(a) * long), spot.color, 0.16 * wave * min(1, spot.light), spot.color, 0, width: i % 5 == 0 ? 2 : 0.8)
        }
    }

    /// The names that fit without covering each other: the chosen note first, then what it is linked to, the hubs, and the nearest.
    private mutating func name(_ spots: [Spot], _ lit: Set<Int>, hovered: String?, measure: (Name) -> CGSize) {
        let core = spots[0]
        var taken = [CGRect(x: core.at.x - core.size * 0.8, y: core.at.y - core.size * 0.5, width: core.size * 1.6, height: core.size)]
        func order(_ i: Int) -> Double { map.points[i].id == chosen ? -3 : map.points[i].id == hovered ? -2.5 : lit.contains(i) ? -2 : map.points[i].isHub ? -1 : spots[i].depth }
        if core.size > 15, core.light > 0.05 { // its own name, in the middle
            let own = Name(id: "", text: String(Settings.assistantName.uppercased().prefix(12)), isStrong: true, isPrivate: false, at: .zero, scale: 1, light: 1), area = measure(own), scale = min(20, core.size * 0.34) / 13
            names.append(Name(id: "", text: own.text, isStrong: true, isPrivate: false, at: CGPoint(x: core.at.x, y: core.at.y - area.height * scale / 2), scale: scale, light: min(1, core.light)))
        }
        for i in spots.indices.dropFirst().sorted(by: { order($0) < order($1) }) where names.count < 40 {
            let point = map.points[i], spot = spots[i], isTop = order(i) < -1.5
            if !isTop, spot.light < 0.3 { continue }
            let text = point.title
            let one = Name(id: point.id, text: text.count > 24 ? text.prefix(23) + "…" : text, isStrong: point.isHub || isTop, isPrivate: point.note?.isPrivate == true, at: CGPoint(x: spot.at.x, y: spot.at.y + spot.size + 4),
                           scale: point.isHub ? 0.96 : min(1, max(0.73, (27 / max(0.3, spot.depth) + 4) / 13)), light: min(1, spot.light * (point.isHub ? 0.95 : 0.85) + 0.1))
            let area = measure(one), at = CGRect(x: one.at.x - area.width * one.scale / 2, y: one.at.y, width: area.width * one.scale, height: area.height * one.scale)
            if point.id != chosen, taken.contains(where: at.insetBy(dx: -3, dy: -1).intersects) { continue }
            taken.append(at)
            names.append(one)
        }
    }
}

/// Compiled when the memory is first opened, like the orb's.
let brainShader = """
#include <metal_stdlib>
using namespace metal;

struct Shape { float4 ends, from, to, look; }; // look: what it is, its radius or how far a line is bowed, its rank or width, its seed
struct Varying { float4 position [[position]]; float2 at; float half_length; float4 from [[flat]]; float4 to [[flat]]; float4 look [[flat]]; };

vertex Varying brainVertex(uint corner [[vertex_id]], uint i [[instance_id]], const device Shape *shapes [[buffer(0)]], constant float4 &view [[buffer(1)]]) {
    Shape s = shapes[i];
    float2 q = float2(corner & 1, corner >> 1) * 2 - 1, middle = (s.ends.xy + s.ends.zw) / 2, way = s.ends.zw - s.ends.xy;
    int kind = int(s.look.x);
    if (kind == 3) return { float4(q, 0, 1), q, 0, s.from, s.to, s.look };
    float half_length = length(way) / 2, room = kind == 1 ? s.look.y * 2.6 + 2 : kind == 2 ? abs(s.look.y) + s.look.z * 3 + 2 : s.look.y;
    float2 right = half_length > 0.001 ? normalize(way) : float2(1, 0), up = float2(-right.y, right.x), at = q * float2(half_length + (kind == 2 ? s.look.z * 3 + 2 : room), room);
    float2 p = middle + right * at.x + up * at.y;
    return { float4(p.x / view.x * 2 - 1, 1 - p.y / view.y * 2, 0, 1), at, half_length, s.from, s.to, s.look };
}

float chance(float2 p) { float3 q = fract(float3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
float chance(float3 p) { p = fract(p * 0.3183 + 0.1); p *= 17.0; return fract(p.x * p.y * p.z * (p.x + p.y + p.z)); }
float cloud(float3 p) {
    float3 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(mix(chance(i), chance(i + float3(1,0,0)), f.x), mix(chance(i + float3(0,1,0)), chance(i + float3(1,1,0)), f.x), f.y),
               mix(mix(chance(i + float3(0,0,1)), chance(i + float3(1,0,1)), f.x), mix(chance(i + float3(0,1,1)), chance(i + float3(1,1,1)), f.x), f.y), f.z);
}
float2x2 swing(float a) { float c = cos(a), s = sin(a); return float2x2(c, -s, s, c); }

// One side of a ball that turns: threads of plasma, and data that blinks on its surface.
float2 surface(float3 p, float time, float seed, float detail) {
    p.yz = swing(seed) * p.yz;
    p.xz = swing(time * (0.25 + fract(seed) * 0.35) + seed) * p.xz;
    float n = cloud(p * 2.4 + seed + 0.9 * cloud(p * 3.7 + time * 0.35));
    float strand = pow(1.0 - abs(2.0 * n - 1.0), 6.0);
    float2 grid = float2(atan2(p.z, p.x) * 3.5, p.y * 6.5), cell = floor(grid);
    float h = chance(cell + floor(seed * 7.0)), off = length(fract(grid) - 0.5);
    float bit = step(0.5, h) * smoothstep(0.34, 0.08, off) * (0.35 + 0.65 * pow(0.5 + 0.5 * sin(time * (0.8 + 3.0 * h) + h * 40.0), 3.0));
    return float2(strand, bit * detail);
}

// The matrix: signs that fall, very faint, and lights that now and then shoot through and light up the signs near them.
float3 matrix_rain(float2 p, float2 size, float4 turned, float time, float3 tint, texture2d<float> signs) {
    constexpr sampler soft(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float runners = 0, near = 0;
    for (int i = 0; i < 7; i++) {
        float every = 5.0 + 1.7 * i, turn_ = time / every + 0.37 * i, slot = floor(turn_), way = fract(turn_) * every / (1.1 + 1.6 * chance(float2(slot, i + 40)));
        if (way > 1.0 || chance(float2(slot, i)) < 0.25) continue; // nothing this time
        bool is_level = chance(float2(slot, i + 10)) < 0.65;
        float lane = floor(chance(float2(slot, i + 20)) * (is_level ? size.y : size.x) / 22.0) * 22.0, along = is_level ? p.x : p.y, off = abs((is_level ? p.y : p.x) - lane), whole = is_level ? size.x : size.y;
        if (chance(float2(slot, i + 30)) < 0.5 && is_level) along = whole - along;
        float behind = way * (whole + 420.0) - along; // how far the light is ahead of this pixel
        float tail = behind > 0 ? exp(-behind / 95.0) : exp(behind / 5.0), fade = smoothstep(0.0, 0.1, way) * smoothstep(1.0, 0.8, way);
        runners += tail * fade * (0.55 * exp(-off * off * 1.6) + 0.10 * exp(-off / 5.0)) + fade * 0.55 * exp(-(behind * behind + off * off) / 14.0);
        near += tail * fade * exp(-off / 26.0);
    }
    float light = 0;
    for (int layer = 0; layer < 2; layer++) {
        float2 cell = layer == 0 ? float2(11, 14) : float2(17, 22), q = p + float2(turned.x * 26.0, -turned.y * 18.0) * (layer + 1.0) + 4000.0;
        float2 at = floor(q / cell), in_cell = fract(q / cell);
        float h = chance(float2(at.x, layer + 3)), rows = 26.0 + 30.0 * h, fall = fract(at.y / rows - time * (0.035 + 0.06 * fract(h * 9.0)) + h * 7.0);
        float sign_ = floor(chance(at + floor(time * (0.15 + 1.2 * chance(at.yx)) + h * 9.0) * 0.17) * 40.0); // each changes in its own time
        float2 uv = (float2(fmod(sign_, 8.0), floor(sign_ / 8.0)) + float2(1.0 - in_cell.x, in_cell.y)) / float2(8, 5);
        float ink = signs.sample(soft, uv).r, is_there = step(0.35, chance(float2(at.x, layer + 90)));
        light += ink * (0.022 + is_there * (0.15 * pow(fall, 5.0) + 0.22 * smoothstep(0.975, 1.0, fall)) + 0.5 * near) * (layer == 0 ? 0.75 : 1.0);
    }
    float2 c = (p - size / 2.0) / size;
    float calm = 0.3 + 0.7 * smoothstep(0.08, 0.5, length(c)); // quiet behind the memory
    return tint * light * calm + (tint * 0.65 + 0.35) * runners * (0.45 + 0.55 * calm);
}

fragment float4 brainFragment(Varying in [[stage_in]], constant float4 &view [[buffer(0)]], texture2d<float> signs [[texture(0)]]) {
    float edge = 0.5 / view.z, far = length(in.at), time = view.w; // edge: half a pixel
    float3 color = in.from.rgb, light = 0;
    int kind = int(in.look.x);
    if (kind == 0) {
        float d = min(1.0, far / in.look.y), fall = 1.0 - d * d;
        light = color * in.from.a * fall * fall * exp(-d * d * 5.0);
    } else if (kind == 1) {
        float r = in.look.y, rank = in.look.z, seed = in.look.w, d = far / r;
        float2 p = in.at / r;
        float detail = smoothstep(5.0, 13.0, r * view.z);
        float z = sqrt(max(0.0, 1.21 - d * d)), wisp = cloud(float3(p * 2.2, seed + time * 0.3)) - 0.5;
        float body = 1.0 - smoothstep(0.45, 1.12 + 0.5 * wisp, d); // it has no edge: it thins out
        float2 front = surface(float3(p, z), time, seed, detail), back = surface(float3(p, -z), time, seed, detail);
        float is_core = rank > 2.5 ? 1.0 : 0.0, heart = exp(-d * d * mix(11.0, 5.0, is_core));
        float3 hot = color * 0.35 + 0.65;
        light = color * (body * (0.10 + 1.15 * front.x + 0.45 * back.x) + 0.34 * exp(-d * d * 1.7) + 0.10 * exp(-d * 1.8));
        light += hot * (body * (0.95 * front.y + 0.35 * back.y) + mix(0.95, 0.35, is_core) * heart + is_core * body * front.x * 0.5);
        if (rank > 0.5) { // a hub, the chosen note and Eris wear a sight that turns
            float around = atan2(p.y, p.x) / 6.28318 + time * (rank > 1.5 ? 0.06 : 0.025) + seed, where = rank > 1.5 ? 1.62 : 1.45;
            float parts = rank > 1.5 ? 3.0 : 40.0, mark = smoothstep(0.0, 0.04, fract(around * parts)) * (1.0 - smoothstep(rank > 1.5 ? 0.62 : 0.3, rank > 1.5 ? 0.7 : 0.42, fract(around * parts)));
            float thick = max(0.018, edge * 1.6 / r);
            if (rank < 2.5) light += hot * mark * exp(-pow((d - where) / thick, 2.0)) * (rank > 1.5 ? 0.85 : 0.35);
        }
        light = (1.0 - exp(-light * 1.75)) * in.from.a * (1.0 - smoothstep(1.9, 2.55, d));
    } else if (kind == 2) {
        float x = clamp(in.at.x / max(0.001, in.half_length), -1.0, 1.0), way = x * 0.5 + 0.5, bow = in.look.y, slope = -2.0 * bow * x / max(0.001, in.half_length);
        float off = abs(in.at.y - bow * (1.0 - x * x)) / sqrt(1.0 + slope * slope);
        off = length(float2(max(0.0, abs(in.at.x) - in.half_length), off));
        float width = max(in.look.z, edge * 2.0), line = (in.look.z / width) * exp(-off * off / (width * width * 0.45)) + 0.12 * exp(-off / width);
        float run = 1;
        if (in.look.w > 0.5) { // bits that stream along it
            float bits = fract((in.at.x + in.half_length) / 46.0 - time * (0.35 + 0.3 * fract(in.look.w * 0.37)) + in.look.w * 0.61);
            run = 0.42 + 0.85 * pow(bits, 7.0);
        }
        light = mix(in.from.rgb * in.from.a, in.to.rgb * in.to.a, way) * line * run;
    } else {
        light = matrix_rain(in.position.xy / view.z, view.xy, in.to, time, color, signs);
    }
    float2 at = in.position.xy / view.z, rim = smoothstep(0.0, 28.0, min(at, view.xy - at)); // it fades into the window, so that nothing shows where it ends
    light *= rim.x * rim.y;
    light += (chance(in.position.xy + fract(time)) - 0.5) / 255.0 * step(0.002, max(light.r, max(light.g, light.b))); // no bands in the soft light
    return float4(light, max(light.r, max(light.g, light.b)));
}
"""

/// Draws it, and takes the mouse, the trackpad and the arrow keys.
final class BrainStage: RestingView, MTKViewDelegate {
    var onClick: (String?) -> Void = { _ in }
    let camera = BrainCamera()
    private var notes: [Note]?, picture = BrainPicture(), isStill = false, wasDrawn = false
    private var grants: [Grant] = []
    private var queue: MTLCommandQueue?
    var pipeline: MTLRenderPipelineState?
    private lazy var signs = device.flatMap(Self.signs)
    private var images: [String: NSImage] = [:], labels: [String: CALayer] = [:]
    private var start: CGPoint?, hasMoved = false, hitNothing = false

    init() {
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        (delegate, clearColor) = (self, MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0))
        wantsLayer = true
        layer?.isOpaque = false
        layer?.masksToBounds = true
        focusRingType = .none
        queue = device?.makeCommandQueue()
        guard let device else { return }
        DispatchQueue.global(qos: .userInitiated).async { // it can take half a second the first time
            let made = Self.pipeline(device)
            DispatchQueue.main.async { [weak self] in self?.pipeline = made }
        }
    }
    static func pipeline(_ device: MTLDevice) -> MTLRenderPipelineState? {
        guard let library = try? device.makeLibrary(source: brainShader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        (descriptor.vertexFunction, descriptor.fragmentFunction) = (library.makeFunction(name: "brainVertex"), library.makeFunction(name: "brainFragment"))
        let target = descriptor.colorAttachments[0]!
        (target.pixelFormat, target.isBlendingEnabled) = (.bgra8Unorm, true) // light adds up
        (target.destinationRGBBlendFactor, target.destinationAlphaBlendFactor) = (.one, .one)
        return try? device.makeRenderPipelineState(descriptor: descriptor)
    }
    required init(coder: NSCoder) { fatalError() }

    /// The signs of the matrix, 8 by 5 of them in one picture.
    static func signs(_ device: MTLDevice) -> MTLTexture? {
        let (wide, high) = (256, 200), all = Array("ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾅﾆﾇﾈﾊﾋﾎﾏﾐﾑﾒ0123456789")
        let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: wide, height: high, mipmapped: false)
        guard let page = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0), let texture = device.makeTexture(descriptor: description), let data = page.data else { return nil }
        let before = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: page, flipped: false)
        for (i, sign) in all.enumerated() {
            let text = NSAttributedString(string: String(sign), attributes: [.font: NSFont.monospacedSystemFont(ofSize: 30, weight: .regular), .foregroundColor: NSColor.white]), area = text.size()
            text.draw(at: CGPoint(x: Double(i % 8) * 32 + 16 - area.width / 2, y: Double(high - 40 - i / 8 * 40) + 20 - area.height / 2))
        }
        NSGraphicsContext.current = before
        texture.replace(region: MTLRegionMake2D(0, 0, wide, high), mipmapLevel: 0, withBytes: data, bytesPerRow: wide)
        return texture
    }

    func show(_ new: [Note], _ allowed: [Grant], _ picture: BrainPicture, isStill: Bool) {
        let old = self.picture
        self.isStill = isStill
        self.picture = picture
        self.picture.map = old.map
        if new != notes || allowed != grants {
            (notes, grants) = (new, allowed)
            self.picture.map = BrainMap(new, allowed, strength: Memory.strength)
            camera.fit(self.picture.map)
            images = images.filter { key, _ in labels[key] != nil }
        } else if old.chosen == picture.chosen, old.fitting == picture.fitting, old.kind == picture.kind { return }
        wasDrawn = false
        camera.touch()
        if old.chosen == picture.chosen, !old.map.points.isEmpty { return } // the user keeps the view they turned to
        if let i = picture.chosen.flatMap({ self.picture.map.index[$0] }) { camera.look(at: self.picture.map.points[i].place) } else { camera.reset() }
    }

    // The picture

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { camera.touch() }
    func draw(in view: MTKView) {
        guard pipeline != nil, window?.occlusionState.contains(.visible) == true, bounds.width > 1 else { return } // nobody sees it
        let now = CACurrentMediaTime()
        preferredFramesPerSecond = camera.isBusy ? 60 : Settings.mode == .eco ? 15 : 30
        camera.step(to: now, picture.map, isStill: isStill, isFree: picture.chosen == nil && camera.hovered == nil && start == nil)
        if isStill, !camera.isBusy, wasDrawn { return }
        wasDrawn = true
        compose(at: isStill ? 0 : now.truncatingRemainder(dividingBy: 3600), size: bounds.size)
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable, let buffer = encode(pass, scale: drawableSize.width / bounds.width) else { return }
        buffer.present(drawable)
        buffer.commit()
        write()
    }

    func compose(at time: Double, size: CGSize) {
        (picture.time, picture.size) = (time, size)
        picture.compose(camera) { self.image(of: $0).size }
    }

    func encode(_ pass: MTLRenderPassDescriptor, scale: Double) -> MTLCommandBuffer? {
        guard let pipeline, let buffer = queue?.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var view = SIMD4(Float(picture.size.width), Float(picture.size.height), Float(scale), Float(picture.time))
        if let shapes = device?.makeBuffer(bytes: picture.shapes, length: picture.shapes.count * MemoryLayout<BrainPicture.Shape>.stride) {
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(shapes, offset: 0, index: 0)
            encoder.setVertexBytes(&view, length: 16, index: 1)
            encoder.setFragmentBytes(&view, length: 16, index: 0)
            encoder.setFragmentTexture(signs, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: picture.shapes.count)
        }
        encoder.endEncoding()
        return buffer
    }

    // The names, each drawn once and then only moved.

    private func key(_ name: BrainPicture.Name) -> String { "\(name.id) \(name.isStrong) \(name.isPrivate) \(name.text)" }
    func image(of name: BrainPicture.Name) -> NSImage {
        if let ready = images[key(name)] { return ready }
        let plain = NSFont.systemFont(ofSize: 13, weight: name.id.isEmpty ? .heavy : name.isStrong ? .semibold : .regular), font = plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 13) } ?? plain
        let text = NSMutableAttributedString(string: name.text, attributes: [.font: font, .foregroundColor: NSColor.white])
        if name.isPrivate, let lock = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Private")?.withSymbolConfiguration(.init(pointSize: 9, weight: .regular).applying(.init(paletteColors: [.white]))) {
            let part = NSTextAttachment()
            part.image = lock
            text.insert(NSAttributedString(string: " "), at: 0)
            text.insert(NSAttributedString(attachment: part), at: 0)
        }
        let area = text.size(), room = name.id.isEmpty ? 12.0 : 0 // its own name is in the brightest place, so it gets a dark shadow
        let image = NSImage(size: CGSize(width: ceil(area.width) + room * 2, height: ceil(area.height) + room * 2), flipped: false) { whole in
            if room > 0 {
                let shadow = NSShadow()
                (shadow.shadowColor, shadow.shadowBlurRadius) = (NSColor(red: 0, green: 0.07, blue: 0.13, alpha: 1), 7)
                NSGraphicsContext.saveGraphicsState()
                shadow.set()
                for _ in 0..<3 { text.draw(in: whole.insetBy(dx: room, dy: room)) }
                NSGraphicsContext.restoreGraphicsState()
            }
            text.draw(in: whole.insetBy(dx: room, dy: room))
            return true
        }
        images[key(name)] = image
        return image
    }

    private func write() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var unused = labels
        for name in picture.names {
            let key = key(name), image = image(of: name), label = unused.removeValue(forKey: key) ?? CALayer()
            if labels[key] == nil {
                label.contentsScale = window?.backingScaleFactor ?? 2
                label.contents = image.layerContents(forContentsScale: label.contentsScale)
                label.bounds.size = image.size
                label.anchorPoint = CGPoint(x: 0.5, y: 0) // its upper edge
                layer?.addSublayer(label)
                labels[key] = label
            }
            label.position = name.at
            label.setAffineTransform(CGAffineTransform(scaleX: name.scale, y: name.scale))
            let rim = min(name.at.x, name.at.y, picture.size.width - name.at.x, picture.size.height - name.at.y) / 28 // as in the shader
            label.opacity = Float(name.light * min(1, max(0, rim)))
        }
        for (key, label) in unused { label.removeFromSuperlayer(); labels[key] = nil }
        CATransaction.commit()
    }

    // For VoiceOver, every note is a button.

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Memory in 3D" }
    override func accessibilityChildren() -> [Any]? {
        (notes ?? []).map { note in
            let one = NoteButton { [weak self] in self?.onClick(note.id) }
            one.setAccessibilityRole(.button)
            one.setAccessibilityLabel(note.id == "me" ? "You" : note.name)
            one.setAccessibilitySelected(picture.chosen == note.id)
            one.setAccessibilityParent(self)
            if let at = camera.hits.first(where: { $0.id == note.id })?.at, let window { one.setAccessibilityFrame(window.convertToScreen(convert(CGRect(x: at.x - 12, y: at.y - 12, width: 24, height: 24), to: nil))) }
            return one
        }
    }
    private final class NoteButton: NSAccessibilityElement {
        let onPress: () -> Void
        init(_ onPress: @escaping () -> Void) { self.onPress = onPress }
        override func accessibilityPerformPress() -> Bool { onPress(); return true }
    }

    // The mouse, the trackpad and the keys

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    private func under(_ event: NSEvent) -> String? { camera.hit(convert(event.locationInWindow, from: nil)) }
    override func mouseMoved(with event: NSEvent) {
        let id = under(event)
        if id != camera.hovered { camera.hovered = id; camera.touch() }
        (id == nil ? NSCursor.openHand : .pointingHand).set()
    }
    override func mouseExited(with event: NSEvent) { camera.hovered = nil; NSCursor.arrow.set() }
    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); (start, hasMoved) = (event.locationInWindow, false) }
    override func mouseDragged(with event: NSEvent) {
        if let start, !hasMoved, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) < 4 { return } // a click that shakes
        hasMoved = true
        NSCursor.closedHand.set()
        camera.turn(-event.deltaX * 0.007, event.deltaY * 0.007)
    }
    override func mouseUp(with event: NSEvent) {
        let id = under(event)
        start = nil
        if event.clickCount == 1 { hitNothing = id == nil }
        if !hasMoved, event.clickCount == 1 ? id != nil : event.clickCount == 2 && hitNothing { click(event.clickCount == 1 ? id : nil) } // twice on nothing: back to the start. After a click on a note it has already moved away
    }
    private func click(_ id: String?) {
        if id == nil || id == "" { camera.reset() }
        onClick(id)
    }
    override func scrollWheel(with event: NSEvent) { camera.zoom(exp(-event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.004 : 0.06))) }
    override func magnify(with event: NSEvent) { camera.zoom(1 / max(0.2, 1 + event.magnification)) }
    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .leftArrow: camera.turn(-0.25, 0)
        case .rightArrow: camera.turn(0.25, 0)
        case .upArrow: camera.turn(0, -0.2)
        case .downArrow: camera.turn(0, 0.2)
        case .pageUp, .pageDown:
            let ids = (notes ?? []).map(\.id), step = event.specialKey == .pageDown ? 1 : -1
            if ids.isEmpty { return }
            onClick(ids[picture.chosen.flatMap(ids.firstIndex).map { ($0 + step + ids.count) % ids.count } ?? 0])
        default:
            switch event.charactersIgnoringModifiers {
            case "+", "=": camera.zoom(0.8)
            case "-": camera.zoom(1.25)
            case "\u{1B}" where picture.chosen != nil || picture.kind != nil: click(nil)
            default: super.keyDown(with: event)
            }
        }
    }
}

/// Everything has a place of its own, and the camera sees what it flies to.
func brainCheck() {
    let notes = (0..<60).map { Note(name: "N\($0)", facts: "[[N\(($0 * 7 + 1) % 60)]]", created: Double($0), kind: Kind.allCases[$0 % 5], project: $0 % 6 == 0 ? "N2" : "") }
    let allowed = BrainMap(notes, (0..<9).map { Grant(kind: .site, place: "\($0).com") })
    precondition(allowed.points.count == 76 && allowed.points.filter { $0.grant != nil }.allSatisfy { $0.parent == allowed.index[BrainMap.permissions] && $0.note == nil })
    let map = BrainMap(notes)
    precondition(map.points.count == 67 && map.index.count == 67 && map.points.dropFirst().allSatisfy { $0.parent != nil } && BrainMap([]).points.count == 7)
    precondition(map.points[map.points[map.index["n6"]!].parent!].id == "n2" && map.points[map.points[map.index["n7"]!].parent!].id == BrainMap.hub(.project))
    for i in map.points.indices { for j in 0..<i { precondition(BrainMap.length(map.points[i].place - map.points[j].place) > 0.07, "\(map.points[i].id) and \(map.points[j].id)") } }
    let camera = BrainCamera()
    for point in map.points.dropFirst() {
        camera.look(at: point.place)
        camera.step(to: 1, map, isStill: true, isFree: false)
        let p = camera.seen(point.place)
        precondition(abs(p.x) < 0.35 && abs(p.y) < 0.35 && p.z > 0.8 && p.z < camera.distance, "\(point.id) \(p)")
    }
}

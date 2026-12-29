import AppKit

/// Where windows are, and putting them back there. Their titles are never read: those tell what someone works on.
/// All boxes count from the top left of the main screen. The same as in windows/places.py; both have to pass "places" in tests/chronos.json.
enum Places {
    struct Box: Codable, Equatable {
        var x, y, w, h: Double
        func overlap(_ other: Box) -> Double { max(0, min(x + w, other.x + other.w) - max(x, other.x)) * max(0, min(y + h, other.y + other.h) - max(y, other.y)) }
    }
    struct Place: Codable, Equatable { var box, screen: Box }
    struct Screen { let full, area: Box } // the area is without the menu bar and the Dock

    // MARK: Working it out

    /// Where the window goes now. Screens may be gone or smaller, and wherever it ends up, its top has to be in reach. Nil if that can't be said.
    static func fit(_ place: Place, _ screens: [Screen]) -> Box? {
        let (box, old) = (place.box, place.screen)
        guard let main = screens.first, box.w >= 1, box.h >= 1 else { return nil }
        let same = screens.first { $0.full == old }
        if same != nil, isReachable(box, screens) { return box }
        let target = same ?? screens.first { $0.full.w == old.w && $0.full.h == old.h } ?? main, area = target.area
        let isSameSize = target.full.w == old.w && target.full.h == old.h
        /// One direction: as far from the edge as before, or in proportion on a screen of another size.
        func line(_ at: Double, _ size: Double, _ oldStart: Double, _ oldSize: Double, _ fullStart: Double, _ start: Double, _ room: Double) -> (Double, Double) {
            let new = min(size, room), free = room - new
            let share = oldSize > size ? min(1, max(0, (at - oldStart) / (oldSize - size))) : 0
            return (min(start + free, max(start, isSameSize ? fullStart + at - oldStart : (start + share * free + 0.5).rounded(.down))), new)
        }
        let (x, w) = line(box.x, box.w, old.x, old.w, target.full.x, area.x, area.w), (y, h) = line(box.y, box.h, old.y, old.h, target.full.y, area.y, area.h)
        return Box(x: x, y: y, w: w, h: h)
    }
    /// Enough of its top edge can be seen to drag it.
    static func isReachable(_ box: Box, _ screens: [Screen]) -> Bool {
        screens.contains { one in
            let area = one.area
            return box.y >= area.y - 8 && box.y <= area.y + area.h - 30 && min(box.x + box.w, area.x + area.w) - max(box.x, area.x) >= min(100, box.w)
        }
    }
    static func isFullScreen(_ box: Box, _ screens: [Screen]) -> Bool {
        screens.contains { box.x <= $0.full.x && box.y <= $0.full.y && box.x + box.w >= $0.full.x + $0.full.w && box.y + box.h >= $0.full.y + $0.full.h }
    }
    /// Which window goes where: one that is there already stays, the others go by their order from front to back. Pairs of (box, window).
    static func match(_ boxes: [Box], _ windows: [Box]) -> [(Int, Int)] {
        var pairs: [(Int, Int)] = [], left = Array(windows.indices)
        for (i, box) in boxes.enumerated() { if let at = left.firstIndex(where: { windows[$0] == box }) { pairs.append((i, left.remove(at: at))) } }
        for i in boxes.indices where !pairs.contains(where: { $0.0 == i }) && !left.isEmpty { pairs.append((i, left.removeFirst())) }
        return pairs.sorted { $0.0 < $1.0 }
    }

    // MARK: Reading

    static func screens() -> [Screen] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0 // macOS counts these from the bottom
        func box(_ rect: CGRect) -> Box { Box(x: rect.minX, y: top - rect.maxY, w: rect.width, h: rect.height) }
        return NSScreen.screens.map { Screen(full: box($0.frame), area: box($0.visibleFrame)) }
    }
    private static let most = 6 // windows of one app

    /// By process, from front to back. Needs no permission. Minimised and full-screen windows, and those on another desktop, have no place.
    static func now() -> [(pid: pid_t, places: [Place])] {
        let screens = screens(), list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        var found: [(pid: pid_t, places: [Place])] = []
        for one in list where one[kCGWindowLayer] as? Int == 0 && one[kCGWindowAlpha] as? Double ?? 1 > 0 {
            guard let pid = one[kCGWindowOwnerPID] as? pid_t, let bounds = one[kCGWindowBounds] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds), rect.width >= 120, rect.height >= 80 else { continue }
            let at = found.firstIndex { $0.pid == pid } ?? found.count
            if at == found.count { found.append((pid, [])) }
            let box = Box(x: rect.minX, y: rect.minY, w: rect.width, h: rect.height)
            guard found[at].places.count < most, !isFullScreen(box, screens), let screen = screens.max(by: { $0.full.overlap(box) < $1.full.overlap(box) }) else { continue }
            found[at].places.append(Place(box: box, screen: screen.full))
        }
        return found
    }

    // MARK: Putting back

    static var isAllowed: Bool { AXIsProcessTrusted() } // never asks by itself
    static let need = "To put windows back in place, I need the Accessibility permission."
    private static var turn = 0
    private static let queue = DispatchQueue(label: "places") // an app that hangs must not hold Eris up
    static func begin() { turn += 1 } // what is still waited for doesn't matter any more

    /// A new app takes a while until its windows are there: a few tries, and then it is left as it is.
    static func put(_ places: [Place], of pid: pid_t, isNew: Bool) {
        guard isAllowed, !places.isEmpty else { return }
        attempt(places, pid, done: [], waits: isNew ? [0.3, 0.7, 1, 2, 3, 5] : [0.1, 0.8], turn)
    }
    private static func attempt(_ places: [Place], _ pid: pid_t, done: [AXUIElement], waits: [Double], _ mine: Int) {
        guard let wait = waits.first, !places.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            guard mine == turn else { return }
            let screens = screens()
            queue.async {
                let windows = movable(pid).filter { one in !done.contains { CFEqual($0, one.window) } }
                let wanted = places.compactMap { place in fit(place, screens).map { (place, $0) } }
                let pairs = match(wanted.map(\.1), windows.map(\.box))
                for (i, k) in pairs where windows[k].box != wanted[i].1 { move(windows[k].window, wanted[i].1) }
                let left = wanted.indices.filter { i in !pairs.contains { $0.0 == i } }.map { wanted[$0].0 }
                DispatchQueue.main.async { attempt(left, pid, done: done + pairs.map { windows[$0.1].window }, waits: Array(waits.dropFirst()), mine) }
            }
        }
    }

    private static func value(_ window: AXUIElement, _ name: String) -> AnyObject? {
        var found: AnyObject?
        return AXUIElementCopyAttributeValue(window, name as CFString, &found) == .success ? found : nil
    }
    /// Its ordinary windows: no dialogs, and none that is minimised or fills the screen.
    private static func movable(_ pid: pid_t) -> [(window: AXUIElement, box: Box)] {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        return (value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).compactMap { window in
            AXUIElementSetMessagingTimeout(window, 1)
            guard value(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole, value(window, kAXMinimizedAttribute) as? Bool != true, value(window, "AXFullScreen") as? Bool != true,
                  let at = value(window, kAXPositionAttribute), let size = value(window, kAXSizeAttribute), CFGetTypeID(at) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
            var point = CGPoint.zero, extent = CGSize.zero
            guard AXValueGetValue(at as! AXValue, .cgPoint, &point), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
            return (window, Box(x: point.x, y: point.y, w: extent.width, h: extent.height))
        }
    }
    /// The size is set before and after: macOS cuts it to the screen the window is on. Whoever refuses stays.
    private static func move(_ window: AXUIElement, _ box: Box) {
        var point = CGPoint(x: box.x, y: box.y), size = CGSize(width: box.w, height: box.h)
        guard let at = AXValueCreate(.cgPoint, &point), let extent = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, at)
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
    }
}

/// No window is moved.
func placesCheck(_ file: String) throws {
    guard let cases = (try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: file))) as? [String: Any])?["places"] as? [String: Any], let fits = cases["fit"] as? [[String: Any]], let matches = cases["match"] as? [[String: Any]] else { preconditionFailure("tests/chronos.json") }
    func box(_ any: Any?) -> Places.Box? { (any as? [Double]).map { .init(x: $0[0], y: $0[1], w: $0[2], h: $0[3]) } }
    for one in fits {
        let screens = (one["screens"] as! [[[Double]]]).map { Places.Screen(full: box($0[0])!, area: box($0[1])!) }, now = Places.fit(.init(box: box(one["box"])!, screen: box(one["screen"])!), screens)
        precondition(now == box(one["to"]), "\(one["what"]!): \(String(describing: now))")
        if let now { precondition(Places.isReachable(now, screens), "\(one["what"]!) is out of reach") }
    }
    for one in matches {
        let pairs = Places.match((one["boxes"] as! [Any]).map { box($0)! }, (one["windows"] as! [Any]).map { box($0)! }).map { [$0.0, $0.1] }
        precondition(pairs == one["pairs"] as! [[Int]], "\(one["what"]!): \(pairs)")
    }
    let screen = Places.Screen(full: .init(x: 0, y: 0, w: 1440, h: 900), area: .init(x: 0, y: 25, w: 1440, h: 800))
    precondition(Places.isFullScreen(.init(x: 0, y: 0, w: 1440, h: 900), [screen]) && !Places.isFullScreen(screen.area, [screen]))
    let now = Places.now() // only looked at
    precondition(now.allSatisfy { $0.places.count <= 6 } && Set(now.map(\.pid)).count == now.count)
}

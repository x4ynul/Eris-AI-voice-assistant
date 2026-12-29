import SwiftUI

/// Finds the text of an error in the window in front, and where it stands. The same as in windows/fault.py.
enum Fault {
    /// Where an error was seen. It keeps no text, only a sign of it, and not beyond the next request.
    struct Spot {
        var element: AXUIElement? // nil if the text was read from a picture
        var range: NSRange? // in a long text, the line that tells of it
        var sign = 0
        let box: CGRect, window: CGWindowID, frame: CGRect // from the top left of the main screen
        let at = Date()

        /// Where it is now. Not on the main thread.
        func now() throws -> CGRect {
            let gone = Refusal(words: "The window has changed since, so I can't show you the place any more. Ask me about the error again.")
            guard let front = try? Look.front(), front.id == window, let frame = Fault.frame(of: window) else { throw gone }
            var box = box.offsetBy(dx: frame.minX - self.frame.minX, dy: frame.minY - self.frame.minY)
            if let element {
                guard Fault.text(element, range)?.hashValue == sign, let now = Fault.box(of: element, range) else { throw gone }
                box = now
            } else if frame.size != self.frame.size { throw gone }
            guard let seen = Fault.visible(box, in: frame) else { throw Refusal(words: "It's outside the part of the window that you can see. Scroll to it and ask me again.") }
            return seen
        }
    }

    static func visible(_ box: CGRect, in frame: CGRect) -> CGRect? {
        let seen = box.intersection(frame)
        return seen.isNull || seen.width < 3 || seen.height < 3 ? nil : seen
    }
    static func frame(of window: CGWindowID) -> CGRect? {
        ((CGWindowListCopyWindowInfo([.optionIncludingWindow], window) as? [[CFString: Any]])?.first?[kCGWindowBounds] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
    }

    // MARK: Elements

    private static func text(_ element: AXUIElement, _ range: NSRange?) -> String? {
        if Selected.isSecret(element) { return nil }
        if let range { return Selected.boxed(range).flatMap { Selected.value(element, kAXStringForRangeParameterizedAttribute, of: $0) as? String } }
        return [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].lazy.compactMap { Selected.value(element, $0) as? String }.first { !$0.isEmpty }
    }
    private static func box(of element: AXUIElement, _ range: NSRange?) -> CGRect? {
        var box = CGRect.zero, size = CGSize.zero
        if let range, let found = Selected.boxed(range).flatMap({ Selected.value(element, kAXBoundsForRangeParameterizedAttribute, of: $0) }), CFGetTypeID(found) == AXValueGetTypeID(), AXValueGetValue(found as! AXValue, .cgRect, &box), box.width > 0 { return box }
        guard let at = Selected.value(element, kAXPositionAttribute), let extent = Selected.value(element, kAXSizeAttribute), CFGetTypeID(at) == AXValueGetTypeID(), CFGetTypeID(extent) == AXValueGetTypeID(),
              AXValueGetValue(at as! AXValue, .cgPoint, &box.origin), AXValueGetValue(extent as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: box.origin, size: size)
    }

    struct Piece { let text: String, isAlert: Bool, element: AXUIElement, start: Int? } // `start` is where the text begins in a longer one

    /// The texts of the window in front, in their order. Nothing of a password field, a button or a menu.
    /// shortcut: at most 1500 elements and two seconds; what comes later in a huge window is not seen.
    static func pieces(of window: AXUIElement) -> [Piece] {
        var found: [Piece] = [], waiting = [(window, false)], count = 0
        let end = Date() + 2
        while let (element, isInAlert) = waiting.popLast(), count < 1500, Date() < end {
            count += 1
            AXUIElementSetMessagingTimeout(element, 0.5)
            let role = Selected.value(element, kAXRoleAttribute) as? String ?? "", subrole = Selected.value(element, kAXSubroleAttribute) as? String ?? ""
            if subrole == kAXSecureTextFieldSubrole || ["AXButton", "AXMenuBar", "AXMenu", "AXMenuItem", "AXMenuButton", "AXPopUpButton", "AXScrollBar", "AXImage"].contains(role) { continue }
            let isAlert = isInAlert || role == "AXSheet" || ["AXDialog", "AXSystemDialog", "AXApplicationAlert", "AXApplicationAlertDialog"].contains(subrole)
            if role == "AXTextArea" { // what can be seen of it: a terminal keeps thousands of lines
                var range = CFRange()
                if let seen = Selected.value(element, kAXVisibleCharacterRangeAttribute), CFGetTypeID(seen) == AXValueGetTypeID(), AXValueGetValue(seen as! AXValue, .cfRange, &range), range.length > 0,
                   let text = text(element, NSRange(location: range.location, length: min(range.length, 20000))) { found.append(Piece(text: text, isAlert: isAlert, element: element, start: range.location)) }
                continue
            }
            if ["AXStaticText", "AXTextField"].contains(role) {
                if let text = text(element, nil) { found.append(Piece(text: text, isAlert: isAlert, element: element, start: nil)) }
                continue
            }
            let inside = Selected.value(element, "AXVisibleRows") as? [AXUIElement] ?? Selected.value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
            waiting += inside.prefix(500).reversed().map { ($0, isAlert) }
        }
        return found
    }

    /// Nil if no element tells of one. Not on the main thread.
    static func inElements() throws -> (text: String, app: String, spot: Spot)? {
        let (front, app) = try Selected.app()
        guard let frame = frame(of: front.id), let window = Selected.element(Selected.value(app, kAXFocusedWindowAttribute)) else { return nil }
        let pieces = pieces(of: window)
        guard let (text, at, line) = Reading.fault(pieces.map { ($0.text, $0.isAlert) }) else { return nil }
        let piece = pieces[at]
        let range = piece.start.map { place(of: line, in: piece.text, from: $0) }
        return (text, front.app, Spot(element: piece.element, range: range, sign: Self.text(piece.element, range)?.hashValue ?? 0, box: box(of: piece.element, range) ?? .zero, window: front.id, frame: frame))
    }
    static func place(of line: Int, in text: String, from start: Int) -> NSRange {
        let lines = Reading.lines(text)
        return NSRange(location: start + lines.prefix(line).reduce(0) { $0 + $1.utf16.count + 1 }, length: lines[line].utf16.count)
    }

    /// The same from a picture of the window, read on this Mac.
    static func inPicture() async throws -> (text: String, app: String, spot: Spot)? {
        let (front, data) = try await Look.see(longest: 3000)
        guard let frame = frame(of: front.id), let lines = await Look.lines(in: data), let best = Reading.pick(lines.map(\.text)) else { return nil }
        return (Reading.around(lines.map(\.text), best.at), front.app, Spot(box: place(lines[best.at].box, in: frame), window: front.id, frame: frame))
    }
    /// From parts of the picture to the screen.
    static func place(_ part: CGRect, in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + part.minX * frame.width, y: frame.minY + part.minY * frame.height, width: part.width * frame.width, height: part.height * frame.height)
    }
}

/// A frame around something on the screen, for a few seconds. It lets every click through and never takes the focus.
final class Mark: NSPanel {
    private static var shown: Mark?
    private static let edge = 7.0
    private var monitor: Any?, activation: NSObjectProtocol?, observer: AXObserver?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// `box` counts from the top left of the main screen, macOS from the bottom.
    static func place(_ box: CGRect, top: Double) -> CGRect { CGRect(x: box.minX, y: top - box.maxY, width: box.width, height: box.height).insetBy(dx: -edge, dy: -edge) }

    init(_ box: CGRect) {
        super.init(contentRect: Self.place(box, top: Double(NSScreen.screens.first?.frame.maxY ?? 0)), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        (isOpaque, backgroundColor, hasShadow, hidesOnDeactivate, ignoresMouseEvents, isReleasedWhenClosed) = (false, .clear, false, false, true, false)
        contentView = NSHostingView(rootView: RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Phase.idle.color, lineWidth: 3).shadow(color: Phase.idle.color.opacity(0.8), radius: 3).accessibilityHidden(true))
    }

    static func show(_ box: CGRect, of window: CGWindowID) {
        hide()
        let mark = Mark(box)
        shown = mark
        mark.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak mark] in if let mark, shown === mark { hide() } }
        // Whoever moves or scrolls the window with the mouse begins with one of these. Other ways are reported by the window.
        mark.monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { _ in hide() }
        mark.activation = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in hide() }
        guard AXIsProcessTrusted(), let owner = (CGWindowListCopyWindowInfo([.optionIncludingWindow], window) as? [[CFString: Any]])?.first?[kCGWindowOwnerPID] as? pid_t,
              AXObserverCreate(owner, { _, _, _, _ in Mark.hide() }, &mark.observer) == .success, let observer = mark.observer else { return }
        let app = AXUIElementCreateApplication(owner)
        AXUIElementSetMessagingTimeout(app, 0.3)
        for name in [kAXWindowMovedNotification, kAXWindowResizedNotification, kAXWindowMiniaturizedNotification, kAXFocusedWindowChangedNotification] { AXObserverAddNotification(observer, app, name as CFString, nil) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }
    static func hide() {
        guard let mark = shown else { return }
        shown = nil
        mark.monitor.map(NSEvent.removeMonitor)
        mark.activation.map(NSWorkspace.shared.notificationCenter.removeObserver)
        if let observer = mark.observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        mark.orderOut(nil)
    }
}

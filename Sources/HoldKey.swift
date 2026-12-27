import AppKit

/// Recognises one key held on its own. Typing or clicking meanwhile means it was meant for something else.
struct HoldGesture {
    enum Action { case none, arm, release }
    private var wasDown = false
    private(set) var isArmed = false

    mutating func update(isDown: Bool, interrupted: Bool) -> Action {
        defer { wasDown = isDown }
        if isArmed, !isDown || interrupted { isArmed = false; return .release }
        if isDown, !wasDown, !interrupted { isArmed = true; return .arm }
        return .none
    }
}

/// Watches the Option keys in every app. It asks macOS whether one is down and how long ago
/// anything else was pressed, so it never sees what is typed and needs no permission.
enum HoldKey {
    private static var gesture = HoldGesture()
    private static var timer: Timer?
    private static var pressedAt = 0.0

    static func start(onArm: @escaping () -> Void, onRelease: @escaping () -> Void) {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.08, repeats: true) { _ in
            let source = CGEventSourceStateID.combinedSessionState
            let flags = CGEventSource.flagsState(source)
            let isDown = flags.contains(.maskAlternate)
            let now = ProcessInfo.processInfo.systemUptime
            if !isDown { pressedAt = now }
            let held = now - pressedAt
            let interrupted = isDown && (
                NSEvent.pressedMouseButtons != 0 || !flags.isDisjoint(with: [.maskCommand, .maskControl, .maskShift])
                || [CGEventType.keyDown, .leftMouseDown].contains { CGEventSource.secondsSinceLastEventType(source, eventType: $0) < held })
            switch gesture.update(isDown: isDown, interrupted: interrupted) {
            case .arm: onArm()
            case .release: onRelease()
            case .none: break
            }
        }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

import Carbon.HIToolbox
import SwiftUI
import UserNotifications

/// A shortcut of the user's choice that opens the search from every app. Off until chosen.
enum ReachKey {
    static let choices: [(name: String, spoken: String, code: Int, flags: Int)] = [
        ("⌃⌥K", "Control Option K", kVK_ANSI_K, controlKey | optionKey), ("⌥⌘K", "Option Command K", kVK_ANSI_K, optionKey | cmdKey), ("⇧⌘Space", "Shift Command Space", kVK_Space, shiftKey | cmdKey)]
    private static var onPress: () -> Void = {}
    private static var letGo: (() -> Void)?
    private(set) static var held = ""
    /// Gives a way to let go of it again, or nil if it is taken. Checks put their own here.
    static var register: (_ code: Int, _ flags: Int) -> (() -> Void)? = { code, flags in
        guard !isTaken(code, flags), let key = HotKeys.hold(2, code, flags, isAlone: true, onPress: { onPress() }) else { return nil }
        return { UnregisterEventHotKey(key) }
    }

    static func start(onPress: @escaping () -> Void) {
        self.onPress = onPress
        use(Settings.store.string(forKey: "reachKey") ?? "")
    }
    /// Whether it works from now on. One that is taken changes nothing.
    @discardableResult static func use(_ name: String) -> Bool {
        guard name != held else { return true }
        var new: (() -> Void)?
        if let one = choices.first(where: { $0.name == name }) {
            new = register(one.code, one.flags)
            if new == nil { return false }
        }
        letGo?()
        (letGo, held) = (new, new == nil ? "" : name)
        return true
    }
    /// By macOS itself, such as for Spotlight. Those of other apps are refused when it is registered.
    private static func isTaken(_ code: Int, _ flags: Int) -> Bool {
        var all: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&all) == noErr, let keys = all?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains { $0[kHISymbolicHotKeyEnabled] as? Bool == true && $0[kHISymbolicHotKeyCode] as? Int == code && $0[kHISymbolicHotKeyModifiers] as? Int == flags }
    }
}

/// Notifications of macOS, off until chosen: for what `Moments` only shows, and for a question that waits, while nobody sees the command centre.
/// They say what kind of thing it is and never what it says, because macOS keeps them and shows them on a locked screen. Nothing can be allowed in them.
enum Notices {
    /// `kind`: nil for a question. Nil if there is to be none.
    static func text(_ kind: Moments.Kind?, isOn: Bool, isSeen: Bool, isPrivate: Bool) -> String? {
        guard isOn, !isSeen, !isPrivate else { return nil }
        return switch kind {
        case nil: "I need your OK before I can go on. Click to see what it is about."
        case .timer: "A timer is up."
        case .reminder: "Something you noted has a date. Click to read it."
        case .schedule: "A skill that starts by itself has news. Click to read it."
        case .trouble: "Something didn't work. Click to read what."
        case .meeting: "Something in your calendar starts soon."
        case .briefing: "Your briefing is ready. Click to read it."
        case .habit, .routine: "I have a suggestion. Click to read it."
        }
    }
    static var isSeen: () -> Bool = { true } // whether the command centre is in view
    static func tell(_ kind: Moments.Kind?) {
        if let text = text(kind, isOn: Settings.store.bool(forKey: "notify"), isSeen: isSeen(), isPrivate: PrivateSession.isOn) { send(text) }
    }
    /// A question that was just asked is under the orb. Only one that nobody answered for a while needs more.
    static func waits(_ isOpen: @escaping () -> Bool) {
        guard Settings.store.bool(forKey: "notify") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + patience) { if isOpen() { tell(nil) } }
    }

    // MARK: macOS. Checks put their own here

    static var patience = 20.0
    static var send: (String) -> Void = { text in
        guard isApp else { return }
        let content = UNMutableNotificationContent()
        (content.title, content.body) = (Settings.assistantName, text) // without a sound
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
    static var ask: (@escaping (Bool) -> Void) -> Void = { done in
        guard isApp else { return done(false) }
        UNUserNotificationCenter.current().requestAuthorization(options: .alert) { isAllowed, _ in DispatchQueue.main.async { done(isAllowed) } }
    }
    static var clear: () -> Void = { if isApp, Settings.store.bool(forKey: "notify") { UNUserNotificationCenter.current().removeAllDeliveredNotifications() } }
    private static var isApp: Bool { Bundle.main.bundlePath.hasSuffix(".app") } // macOS ends any other program that asks

    static func start(open: @escaping () -> Void) {
        click.open = open
        if isApp { UNUserNotificationCenter.current().delegate = click }
    }
    private static let click = Click()
    private final class Click: NSObject, UNUserNotificationCenterDelegate {
        var open: () -> Void = {}
        func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
            DispatchQueue.main.async { self.open(); done() }
        }
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .list]) }
    }
}

/// In the settings: the shortcut and the notifications.
struct ReachSettings: View {
    @AppStorage("reachKey") private var key = ""
    @AppStorage("notify") private var notifies = false
    @State private var refused = ""
    @State private var isDenied = false

    var body: some View {
        row("Shortcut to find things") {
            Picker("Shortcut to find things", selection: Binding { key } set: { new in
                if ReachKey.use(new) { (key, refused) = (new, "") } else { refused = new }
            }) {
                Text("Off").tag("")
                ForEach(ReachKey.choices, id: \.name) { Text($0.name).tag($0.name).accessibilityLabel($0.spoken) }
            }
        }
        if !refused.isEmpty { note("\(refused) is taken by macOS or another app, so nothing was changed. Try another one.", color: warning) }
        else if !key.isEmpty, ReachKey.held != key { note("\(key) is taken by macOS or another app now. Try another one.", color: warning) }
        else { note(key.isEmpty ? "⌘K finds anything in this window. A shortcut here opens it from every app." : "\(key) opens this window and its search from every app.") }
        if !NSApp.isFullKeyboardAccessEnabled { // macOS then stops only at text boxes and lists, in every app
            row("Reach every button with Tab") { Chip(title: "Turn on…") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!) } }
            note("For that, switch on “Keyboard navigation” in System Settings, under Keyboard.")
        }
        row("Notifications") {
            Toggle("Notifications", isOn: Binding { notifies } set: { isWanted in
                (notifies, isDenied) = (false, false)
                if isWanted { Notices.ask { (notifies, isDenied) = ($0, !$0) } }
            })
        }
        if isDenied {
            note("macOS doesn't let me send them. Allow it in System Settings, then switch this on again.", color: warning)
            Chip(title: "Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }
        } else {
            note("While this window is out of sight: for what I only show and don't say, and for a question that has waited for \(Int(Notices.patience)) seconds. They never say what it is about, and there are none in a private session.")
        }
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack {
            Text(title).lineLimit(1).accessibilityHidden(true)
            Spacer(minLength: 8)
            control().labelsHidden().fixedSize()
        }
        .id(title)
    }
    private func note(_ text: String, color: Color = .white.opacity(0.6)) -> some View { Text(text).font(.system(size: 11)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true) }
}

/// Registers nothing and sends nothing: both are replaced.
func reachCheck(_ file: String) throws {
    struct Case: Decodable { let kind: String?, on: Bool, seen: Bool, `private`: Bool, text: String? }
    struct Cases: Decodable { let notices: [Case] }
    struct File: Decodable { let reach: Cases }
    for one in try JSONDecoder().decode(File.self, from: Data(contentsOf: URL(fileURLWithPath: file))).reach.notices {
        precondition(Notices.text(one.kind.map { Moments.Kind(rawValue: $0)! }, isOn: one.on, isSeen: one.seen, isPrivate: one.private) == one.text, one.kind ?? "a question")
    }
    let register = ReachKey.register
    defer { ReachKey.use(""); ReachKey.register = register }
    var log: [String] = []
    ReachKey.register = { code, flags in
        guard code != kVK_Space else { return nil }
        log.append("hold \(flags)")
        return { log.append("let go \(flags)") }
    }
    let first = controlKey | optionKey, second = optionKey | cmdKey
    precondition(ReachKey.use("⌃⌥K") && ReachKey.use("⌃⌥K") && ReachKey.held == "⌃⌥K")
    precondition(!ReachKey.use("⇧⌘Space") && ReachKey.held == "⌃⌥K", "a taken one changes nothing")
    precondition(ReachKey.use("⌥⌘K") && ReachKey.use("") && ReachKey.held.isEmpty && ReachKey.use("nonsense"))
    precondition(log == ["hold \(first)", "hold \(second)", "let go \(first)", "let go \(second)"], "\(log)")
}

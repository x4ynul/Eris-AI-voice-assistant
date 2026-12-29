import AppKit

/// Why something isn't read, in words for the user.
struct Refusal: Error { let words: String }

/// The text that is selected in the app in front, as macOS hands it out. Nothing is ever copied for it.
/// The same as in windows/selected.py.
enum Selected {
    /// What can be done with the field it is in. Not the field itself, so that the rules can be tried without one.
    struct Field {
        var selected: () -> String?, range: () -> NSRange?
        var select: (NSRange) -> Bool, put: (String) -> Bool
        var text: (NSRange) -> String? // what stands there
        var isWritable: () -> Bool
    }

    /// One selection. It can be replaced only if the field says where it is and what stands there: else nobody could tell whether it worked.
    final class Change: Codable {
        let app: String, old: String
        private let field: Field, range: NSRange?
        private var done: (range: NSRange, text: String)?
        let canReplace: Bool

        init?(_ field: Field, app: String) {
            guard let text = field.selected(), text.contains(where: { !$0.isWhitespace }) else { return nil }
            (self.field, self.app, old) = (field, app, text)
            range = field.range()
            canReplace = range.map { $0.length > 0 && field.isWritable() && field.text($0) == text } ?? false
        }
        /// It holds the user's text, so it is never written down, and ends with the app.
        init(from decoder: Decoder) throws { throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "")) }
        func encode(to encoder: Encoder) throws {}

        /// An app may need a moment, or say yes and do nothing.
        private func put(_ text: String, at place: Int) -> NSRange? {
            let range = NSRange(location: place, length: text.utf16.count)
            guard field.put(text) else { return nil }
            for i in 0..<6 {
                if field.text(range) == text { return range }
                if i < 5 { Thread.sleep(forTimeInterval: 0.08) }
            }
            return nil
        }
        /// Nil if it worked, or why not. Not on the main thread: an app that hangs must not hold Eris up.
        func replace(with new: String) -> String? {
            guard canReplace, let range, done == nil else { return "I can't change the text there." }
            guard field.selected() == old, field.range() == range else { return "You have selected something else since, so I left the text as it is." }
            if let now = put(new, at: range.location) {
                done = (now, new)
                return nil
            }
            return field.text(range) == old ? "\(app) didn't take the new text, so nothing has changed." : "\(app) didn't take the new text the way I wrote it. Look at it, and undo it there if it isn't right."
        }
        func takeBack() -> String? {
            guard let done, field.text(done.range) == done.text, field.isWritable() else { return Undo.changed }
            guard field.select(done.range), field.selected() == done.text, put(old, at: done.range.location) != nil else { return "Couldn't undo it" }
            self.done = nil
            return nil
        }
    }

    static let need = "To read that, I need the Accessibility permission. Turn me on under Accessibility in System Settings, in Privacy & Security."

    // MARK: Accessibility

    static func value(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var found: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &found) == .success ? found : nil
    }
    static func value(_ element: AXUIElement, _ name: String, of given: CFTypeRef) -> AnyObject? {
        var found: AnyObject?
        return AXUIElementCopyParameterizedAttributeValue(element, name as CFString, given, &found) == .success ? found : nil
    }
    static func element(_ value: AnyObject?) -> AXUIElement? { value.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil } }
    static func boxed(_ range: NSRange) -> AXValue? { var range = CFRange(location: range.location, length: range.length); return AXValueCreate(.cfRange, &range) }
    static func isSecret(_ element: AXUIElement) -> Bool { value(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole }

    /// The app in front, if it may be read at all. `Excluded`, password managers and private windows are told apart by names.
    static func app() throws -> (front: Look.Front, element: AXUIElement) {
        guard AXIsProcessTrusted() else { throw Refusal(words: need) } // never asks by itself
        let front = try Look.front(), app = AXUIElementCreateApplication(front.owner)
        AXUIElementSetMessagingTimeout(app, 1)
        if let window = element(value(app, kAXFocusedWindowAttribute)), let title = value(window, kAXTitleAttribute) as? String { try Look.allow(front.app, title, front.owner) } // without the permission for the screen, the other list has no titles
        return (front, app)
    }

    static func read() throws -> (text: String, change: Change) {
        let (front, app) = try app(), nothing = Refusal(words: "I can't see any selected text in \(front.app).")
        guard let element = element(value(app, kAXFocusedUIElementAttribute)) else { throw nothing }
        AXUIElementSetMessagingTimeout(element, 1)
        if isSecret(element) { throw Refusal(words: "That is a password field. I don't read those.") }
        guard let change = Change(field(element), app: front.app) else { throw nothing }
        guard change.old.count <= Reading.most else { throw Refusal(words: "That is too much text for me at once. Select a smaller part of it.") }
        return (change.old, change)
    }

    static func field(_ element: AXUIElement) -> Field {
        Field(selected: {
            if isSecret(element) { return nil }
            if let text = value(element, kAXSelectedTextAttribute) as? String, !text.isEmpty { return text }
            // Web pages have marks instead of places.
            return value(element, "AXSelectedTextMarkerRange").flatMap { value(element, "AXStringForTextMarkerRange", of: $0) as? String }
        }, range: {
            guard let found = value(element, kAXSelectedTextRangeAttribute), CFGetTypeID(found) == AXValueGetTypeID() else { return nil }
            var range = CFRange()
            return AXValueGetValue(found as! AXValue, .cfRange, &range) ? NSRange(location: range.location, length: range.length) : nil
        }, select: { range in
            boxed(range).map { AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, $0) == .success } ?? false
        }, put: { AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, $0 as CFString) == .success
        }, text: { range in
            boxed(range).flatMap { value(element, kAXStringForRangeParameterizedAttribute, of: $0) as? String }
        }, isWritable: {
            var isSettable = DarwinBoolean(false)
            return !isSecret(element) && AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &isSettable) == .success && isSettable.boolValue
        })
    }
}

/// Looked at only when the user asks for it, in that request.
enum Clipboard {
    static let isSecret = "What's on your clipboard is marked as secret, like a password, so I don't read it."

    static func read(_ board: NSPasteboard = .general) throws -> String {
        let types = Set((board.types ?? []).map(\.rawValue))
        if !types.isDisjoint(with: ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "com.agilebits.onepassword"]) { throw Refusal(words: isSecret) }
        if let source = board.string(forType: .init("org.nspasteboard.source")) { try Look.allow(NSWorkspace.shared.urlForApplication(withBundleIdentifier: source)?.deletingPathExtension().lastPathComponent ?? "that app", "", id: source) }
        if let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !files.isEmpty {
            throw Refusal(words: "There \(files.count == 1 ? "is a file" : "are \(files.count) files") on your clipboard: \(Workspaces.list(files.map(\.lastPathComponent))).")
        }
        if let text = board.string(forType: .string), text.contains(where: { !$0.isWhitespace }) {
            guard text.count <= Reading.most else { throw Refusal(words: "There is a very long text on your clipboard, with \(text.count) characters. That is too much for me at once.") }
            return text
        }
        throw Refusal(words: types.isDisjoint(with: ["public.png", "public.tiff", "public.jpeg"]) ? "There is no text on your clipboard." : "There is a picture on your clipboard, and no text.")
    }
    static func write(_ text: String, to board: NSPasteboard = .general) {
        board.clearContents()
        board.setString(text, forType: .string)
    }
}

/// Without anybody's window, and with a clipboard of its own.
func selectedCheck() {
    /// A text field that lives here.
    final class Fake {
        var text: NSString, at: NSRange, isWritable = true, isDeaf = false
        init(_ text: String, _ at: NSRange) { (self.text, self.at) = (text as NSString, at) }
        func part(_ range: NSRange) -> String? { NSMaxRange(range) <= text.length ? text.substring(with: range) : nil }
        var field: Selected.Field {
            .init(selected: { self.part(self.at) }, range: { self.at }, select: { self.at = $0; return true }, put: { new in
                if self.isDeaf { return true }
                self.text = self.text.replacingCharacters(in: self.at, with: new) as NSString
                self.at = NSRange(location: self.at.location + new.utf16.count, length: 0)
                return true
            }, text: { self.part($0) }, isWritable: { self.isWritable })
        }
    }
    let one = Fake("Dear Anna, helo 👋 there. Bye", NSRange(location: 11, length: 7)), change = Selected.Change(one.field, app: "Notes")!
    precondition(change.old == "helo 👋" && change.canReplace && change.replace(with: "Hello 👋,") == nil && one.text == "Dear Anna, Hello 👋, there. Bye")
    precondition(change.replace(with: "x") != nil && change.takeBack() == nil && one.text == "Dear Anna, helo 👋 there. Bye" && change.takeBack() == Undo.changed)
    // Something else is selected, or the user went on writing.
    let two = Fake("one two", NSRange(location: 0, length: 3)), other = Selected.Change(two.field, app: "Notes")!
    two.at = NSRange(location: 4, length: 3)
    precondition(other.replace(with: "1")?.contains("something else") == true && two.text == "one two")
    two.at = NSRange(location: 0, length: 3)
    precondition(other.replace(with: "1") == nil && two.text == "1 two")
    two.text = "11 two"
    precondition(other.takeBack() == nil && two.text == "one1 two") // what stands there is still Eris's
    let deaf = Fake("one", NSRange(location: 0, length: 3)), lost = Selected.Change(deaf.field, app: "Notes")!
    deaf.isDeaf = true
    precondition(lost.replace(with: "1") == "Notes didn't take the new text, so nothing has changed.")
    deaf.isWritable = false
    precondition(Selected.Change(deaf.field, app: "")?.canReplace == false && Selected.Change(Fake("a  b", NSRange(location: 1, length: 2)).field, app: "") == nil)

    // As a line of the activity: it can be taken back, and is never written down.
    Activity.isChecking = true
    defer { Activity.endPrivate(); Activity.isChecking = false }
    let three = Fake("one", NSRange(location: 0, length: 3)), kept = Selected.Change(three.field, app: "Notes")!
    precondition(kept.replace(with: "two") == nil)
    let undo = Undo(files: [], isSecret: true, selection: kept)
    precondition(!String(decoding: try! JSONEncoder().encode(undo), as: UTF8.self).contains("one"))
    Activity.add("shorten it", "Changed the selected text", "the text in Notes", level: .files, group: UUID(), undo: undo)
    precondition(Activity.takeBack(Activity.all.last!) == nil && three.text == "one")

    let board = NSPasteboard(name: .init("app.eris.check-\(getpid())"))
    defer { board.releaseGlobally() }
    func problem() -> String { do { return "read: " + (try Clipboard.read(board)) } catch { return (error as! Refusal).words } }
    Clipboard.write("Hello", to: board)
    precondition(problem() == "read: Hello")
    for type in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"] {
        Clipboard.write("hunter2", to: board)
        board.setString("", forType: .init(type))
        precondition(problem() == Clipboard.isSecret)
    }
    Clipboard.write("hunter2", to: board)
    board.setString("com.bitwarden.desktop", forType: .init("org.nspasteboard.source"))
    precondition(problem().contains("passwords"))
    Clipboard.write(" \n", to: board)
    precondition(problem() == "There is no text on your clipboard.")
}

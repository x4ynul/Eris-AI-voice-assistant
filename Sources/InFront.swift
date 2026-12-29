import AppKit

/// What was read for one request, and is forgotten after it.
struct Seen {
    let text: String
    let source: String // such as "the text that the user selected in Pages"
    let did: String, place: String // for the activity, which never gets the text
    var change: Selected.Change?

    static func read(_ wish: Reading.Wish) async throws -> Seen {
        switch wish.of {
        case "selection":
            let (text, change) = try await Task.detached { try Selected.read() }.value
            return Seen(text: text, source: "the text that the user selected in \(change.app)", did: "Read the selected text", place: change.app, change: change)
        case "clipboard": return Seen(text: try await MainActor.run { try Clipboard.read() }, source: "the text on the user's clipboard", did: "Read the clipboard", place: "")
        case "picture":
            guard let file = Pictures.find(wish.name) else { throw Refusal(words: "I can't find a picture called “\(wish.name)” on your desktop or in Downloads, Pictures or Documents. Tell me where it is, such as ~/Projects/\(wish.name).") }
            return Seen(text: try await Pictures.text(in: file), source: "the text in the picture \(file.lastPathComponent)", did: "Read a picture", place: file.path)
        default:
            let (front, data) = try await Look.see(longest: 4000)
            guard let lines = await Look.lines(in: data) else { throw Look.Problem.failed("no text recognition") }
            if lines.isEmpty { throw Refusal(words: "I can't read any text in that window.") }
            return Seen(text: lines.map(\.text).joined(separator: "\n"), source: "the text in the window of \(front.app)", did: "Read the text in a window", place: front.app)
        }
    }
}

/// Files that the user names, read with the text recognition of this Mac.
enum Pictures {
    private static let endings: Set = ["png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "bmp", "gif", "webp"]
    private static var folders: [URL] { ["Desktop", "Downloads", "Pictures", "Documents"].map { FileManager.default.homeDirectoryForCurrentUser.appending(path: $0) } + [Guard.workspace, Guard.reports] }

    /// By its path, or by its name in the usual folders, the newest one first. "Receipt" also finds "receipt.png".
    static func find(_ name: String, in folders: [URL]? = nil, isFine: (String) -> Bool = Guard.isOrdinary) -> URL? {
        func isPicture(_ file: URL) -> Bool { endings.contains(file.pathExtension.lowercased()) && isFine(file.path) && isFine(file.resolvingSymlinksInPath().path) && FileManager.default.isReadableFile(atPath: file.path) }
        if name.hasPrefix("/") || name.hasPrefix("~") { return [URL(fileURLWithPath: (name as NSString).expandingTildeInPath).standardizedFileURL].first(where: isPicture) }
        let wanted = WakeWord.words(name)
        func written(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        return (folders ?? self.folders).flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? [] }
            .filter { [WakeWord.words($0.lastPathComponent), WakeWord.words($0.deletingPathExtension().lastPathComponent)].contains(wanted) && isPicture($0) }
            .max { written($0) < written($1) }
    }
    static func text(in file: URL) async throws -> String {
        let name = file.lastPathComponent, size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= 50_000_000 else { throw Refusal(words: "\(name) is too large for me to read.") }
        guard let data = try? Data(contentsOf: file), let lines = await Look.lines(in: data) else { throw Refusal(words: "I couldn't open \(name) as a picture.") }
        let text = lines.map(\.text).joined(separator: "\n")
        guard !text.isEmpty else { throw Refusal(words: "I can't read any text in \(name).") }
        return String(text.prefix(Reading.most))
    }
}

extension AppDelegate {
    /// "Explain what I selected", "What's on my clipboard?", "What does this error mean?"
    func inFront(_ text: String, typed: Bool = false) -> Bool {
        guard let wish = Reading.wish(in: text) else { return false }
        if wish.act == "show" { return point(text) }
        if wish.of == "answer" {
            guard let last = state.log.last(where: { !$0.fromUser }) else { return answer(text, "There is no answer yet that I could copy.") }
            Clipboard.write(last.text)
            Activity.add(text, "Copied an answer", "To the clipboard")
            fallSilent()
            show(.idle, "Copied") // not in the conversation, or the next one would copy this
            settle(after: 1.2)
            return true
        }
        if wish.of == "picture", !wish.name.contains("."), Pictures.find(wish.name) == nil { return false } // perhaps it was no name
        fallSilent()
        let turn = looking
        show(.thinking, text, replacing: typed)
        Task { @MainActor in
            do {
                if wish.act == "error" { return try await explain(wish, text, typed, turn) }
                let seen = try await Seen.read(wish)
                guard looking == turn else { return } // stopped, or something else was asked
                Activity.add(text, seen.did, seen.place)
                switch wish.act {
                case "say": _ = replied(text, Timeline.Reply(text: Reading.shown(seen.text), isPrivate: true, isOutside: true), typed: typed)
                case "copy":
                    Clipboard.write(seen.text)
                    _ = answer(text, "I copied the text, \(seen.text.split(whereSeparator: \.isWhitespace).count) words.")
                case "rewrite": rewrite(text, seen)
                default: ask(text, typed: typed, read: Reading.note("answer", seen.source, seen.text))
                }
            } catch { if looking == turn { _ = refuseToLook(text, Look.words(for: error)) } }
        }
        return true
    }

    /// The AI writes the new text apart from the conversation. It replaces the old one only after an OK.
    private func rewrite(_ text: String, _ seen: Seen) {
        guard !brain.isFull else { return _ = answer(text, Settings.mode.refusal) }
        state.log.append(Entry(fromUser: true, text: text))
        var isOver = false
        let job = brain.work(on: text, below: Job(prompt: text, isDeep: false), hasReadOthers: true, read: Reading.note("rewrite", seen.source, seen.text)) { [weak self] reply, problem in
            isOver = true
            self?.rewriting = nil
            if let self, problem != Brain.stopped { self.rewritten(text, seen, reply, problem) }
        }
        if !isOver { rewriting = job }
    }
    private func rewritten(_ text: String, _ seen: Seen, _ reply: String, _ problem: String?) {
        if let problem { return tell(problem.capitalizedFirst + (problem.hasSuffix(".") ? "" : ".")) }
        let new = Reading.cleaned(reply, seen.text)
        if new.isEmpty { return tell("I got no new text for that, so I left it as it is.") }
        if new == seen.text { return tell("There is nothing to change in it.") }
        let entry = Entry(fromUser: false, text: new, isSecret: true, isOutside: true)
        Talks.leaveOut(entry) // it says what the user's text said
        state.log.append(entry)
        let offer = "Say “copy that”, and I'll copy it."
        guard let change = seen.change, change.canReplace else { return tell((new.count <= 300 ? "\(new)\n" : "The new text is in our conversation. ") + offer, isLogged: false) }
        brain.ask(Approval(job: Job(prompt: text, isDeep: false), concern: "replace the selected text in \(change.app)", detail: new, level: .files, grant: nil, isAboutNote: true) { [weak self] isAllowed, _ in
            guard isAllowed else { return Activity.add(text, "Held back: replacing the selected text", change.app, isHeld: true, level: .files) }
            DispatchQueue.global(qos: .userInitiated).async {
                let problem = change.replace(with: new)
                DispatchQueue.main.async {
                    if let problem { self?.tell("\(problem) \(offer)", isLogged: false) } else {
                        Activity.add(text, "Changed the selected text", "the text in \(change.app)", level: .files, group: UUID(), undo: Undo(files: [], isSecret: true, selection: change))
                        self?.tell("Done. Say “undo all of that” to take it back.", isLogged: false)
                    }
                }
            }
        })
        askForConsent()
    }

    // MARK: Errors

    /// The AI gets only the text of the error, not the window. Without one, "this error" is shown to it as "look at this" would.
    func explain(_ wish: Reading.Wish, _ text: String, _ typed: Bool, _ turn: Int) async throws {
        var seen: (text: String, app: String, spot: Fault.Spot)?
        do {
            if AXIsProcessTrusted() { seen = try await Task.detached { try Fault.inElements() }.value }
            if seen == nil, looking == turn, wish.isSure || CGPreflightScreenCaptureAccess() { seen = try await Fault.inPicture() }
        } catch where !wish.isSure {} // it may not be about the screen at all
        guard looking == turn else { return }
        guard let seen else { return _ = wish.isSure ? look(text, typed: typed, isSure: true) : ask(text, typed: typed) }
        Activity.add(text, "Read an error in a window", seen.app)
        if ask(text, typed: typed, read: Reading.note("error", "the window of \(seen.app)", seen.text)) { found = seen.spot }
    }

    /// "Show me where", right after an error was explained. Otherwise it is about something else.
    private func point(_ text: String) -> Bool {
        guard let spot = found, -spot.at.timeIntervalSinceNow < 600 else { return false }
        fallSilent()
        let turn = looking
        Task { @MainActor in
            do {
                let box = try await Task.detached { try spot.now() }.value
                guard looking == turn else { return }
                Mark.show(box, of: spot.window)
                show(.idle, "Here")
                settle(after: 1.5)
            } catch { if looking == turn { _ = answer(text, Look.words(for: error)) } }
        }
        return true
    }
}

/// Files in a temporary folder, and a mark that is never shown.
func inFrontCheck() throws {
    let place = FileManager.default.temporaryDirectory.appending(path: "eris-front-\(UUID().uuidString)").resolvingSymlinksInPath()
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: place) }
    // One line of text at the right bottom of a picture.
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 900, height: 400).fill()
    ("Connection failed" as NSString).draw(at: NSPoint(x: 450, y: 60), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
    NSGraphicsContext.restoreGraphicsState()
    let file = place.appending(path: "Receipt 3.png")
    try image.representation(using: .png, properties: [:])!.write(to: file)
    try Data("x".utf8).write(to: place.appending(path: "receipt 3.txt"))
    try Data("x".utf8).write(to: place.appending(path: "secret.png"))
    func find(_ name: String) -> String? { Pictures.find(name, in: [place], isFine: { !$0.contains("secret") })?.lastPathComponent }
    precondition(find("receipt 3") == "Receipt 3.png" && find("Receipt 3.PNG") == "Receipt 3.png" && find(file.path) == "Receipt 3.png")
    precondition(find("receipt") == nil && find("secret.png") == nil && find(place.appending(path: "receipt 3.txt").path) == nil && find(place.appending(path: "secret.png").path) == nil)

    var text = "", box = CGRect.zero
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        text = (try? await Pictures.text(in: file)) ?? ""
        box = await Look.lines(in: (try? Data(contentsOf: file)) ?? Data())?.first?.box ?? .zero
        done.signal()
    }
    precondition(done.wait(timeout: .now() + 30) == .success && text == "Connection failed", text)
    let frame = CGRect(x: 100, y: 200, width: 900, height: 400), spot = Fault.place(box, in: frame)
    precondition(spot.minX > 530 && spot.minX < 570 && spot.midY > 480 && spot.midY < 530, "\(spot)") // from the top left
    precondition(Fault.visible(spot, in: frame) != nil && Fault.visible(spot.offsetBy(dx: 0, dy: 400), in: frame) == nil)
    precondition(Fault.place(of: 1, in: "ab 👋\nerror: x\n", from: 10) == NSRange(location: 16, length: 8))
    precondition(Mark.place(CGRect(x: 10, y: 20, width: 30, height: 40), top: 900) == CGRect(x: 3, y: 833, width: 44, height: 54))
    let mark = Mark(CGRect(x: 10, y: 20, width: 30, height: 40))
    precondition(mark.ignoresMouseEvents && !mark.canBecomeKey && !mark.canBecomeMain && !mark.isVisible && mark.styleMask.contains(.nonactivatingPanel))
}

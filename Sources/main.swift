import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let state = OrbState()
    private let brain = Brain()
    private let listener = Listener()
    private let speaker = Speaker()
    private var statusItem: NSStatusItem?
    private var hideWork: DispatchWorkItem?
    private var chargeWork: DispatchWorkItem?
    private var quietWork: DispatchWorkItem?
    private var openedByCharge = false
    private var isListening = false
    private var isTeaching = false
    private var handsFree = false
    private var keepTalking = false
    private var announcements: [String] = [] // answers that arrived while the user was talking or being answered

    private lazy var centre: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = Settings.assistantName
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.delegate = self
        window.contentView = NSHostingView(rootView: CommandCentre(
            state: state, renderer: OrbRenderer(state: state, alwaysShown: true),
            actions: CentreActions(
                talk: { [weak self] in self?.listen(handsFree: true) },
                stop: { [weak self] in self?.stop() },
                send: { [weak self] in self?.ask($0, typed: true) },
                preview: { [weak self] in self?.previewVoice() },
                teach: { [weak self] in self?.teachName() },
                cancel: { [weak self] in self?.brain.cancel($0) },
                newConversation: { [weak self] in self?.newConversation() },
                begin: { [weak self] in self?.begin() })))
        window.center()
        window.setFrameAutosaveName("CommandCentre")
        return window
    }()
    private lazy var panel = OrbPanel(state: state) { [weak self] in self?.stop() }

    // MARK: Starting up

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "circle.hexagongrid.circle", accessibilityDescription: "Eris")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Command Centre", action: #selector(openCentre), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Hold ⌥ to talk", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Stop", action: #selector(stop), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        NSApp.mainMenu = mainMenu()

        speaker.onIdle = { [weak self] in
            guard let self else { return }
            if self.brain.foreground != nil { self.state.phase = .thinking; self.updateStandby() } else { self.settle() }
        }
        speaker.onLevel = { [weak self] in self?.state.level = $0 }
        listener.onText = { [weak self] in
            guard let self, self.isListening else { return }
            self.state.caption = $0
            if self.handsFree { self.finishWhenQuiet() }
        }
        listener.onLevel = { [weak self] in if self?.isListening == true { self?.state.level = $0 } }
        listener.onWake = { [weak self] in self?.woke($0) }
        brain.onBackgroundChange = { [weak self] in self?.state.tasks = self?.brain.background ?? [] }
        _ = Settings.store // loading it posts the notification below, which would read it again and deadlock
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.updateStandby()
        }

        // `open Eris.app --args --ask "..." [--typed]` tests everything except the microphone.
        let arguments = CommandLine.arguments
        if let i = arguments.firstIndex(of: "--ask"), i + 1 < arguments.count {
            startListening()
            ask(arguments[i + 1], typed: arguments.contains("--typed"))
        } else {
            if Settings.onboarded { startListening() }
            openCentre()
        }
    }

    private func startListening() {
        HoldKey.start(onArm: { [weak self] in self?.armed() }, onRelease: { [weak self] in self?.released() })
        Listener.requestPermissions { [weak self] in self?.updateStandby() }
    }

    /// The first-launch questions have been answered.
    private func begin() {
        Settings.store.set(true, forKey: "onboarded")
        centre.title = Settings.assistantName
        startListening()
        let hello = "Hi\(Settings.userName.isEmpty ? "" : ", \(Settings.userName)"). I'm \(Settings.assistantName). Good to meet you."
        show(.speaking, hello)
        speaker.say(hello)
    }

    func applicationWillTerminate(_ notification: Notification) { brain.cancelAll() }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openCentre()
        return false
    }

    @objc private func openCentre() {
        NSApp.setActivationPolicy(.regular) // in the Dock and app switcher only while the window is open
        centre.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Hides instead of closing: a Metal view never animates again once its window has closed.
    func windowShouldClose(_ window: NSWindow) -> Bool {
        window.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) { panel.orderOut(nil) } // one orb at a time

    /// Without a main menu, copy, paste and Command-W do nothing.
    private func mainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for (title, action, key) in items { menu.addItem(withTitle: title, action: action, keyEquivalent: key) }
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        add("Eris", [("Hide", #selector(NSApplication.hide), "h"), ("Quit", #selector(NSApplication.terminate), "q")])
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                     ("Paste", #selector(NSText.paste), "v"), ("Select All", #selector(NSText.selectAll), "a")])
        add("Window", [("Minimise", #selector(NSWindow.performMiniaturize), "m"), ("Close", #selector(NSWindow.performClose), "w")])
        return main
    }

    // MARK: Listening

    /// The key is being held. Show the orb powering up, then listen.
    private func armed() {
        let charge = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if !self.state.visible {
                self.openedByCharge = true
                self.show(.idle, "")
            }
            let fire = DispatchWorkItem { [weak self] in self?.listen(handsFree: false) }
            self.chargeWork = fire
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, Settings.hold - 0.4), execute: fire)
        }
        chargeWork = charge
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: charge)
    }

    private func released() {
        chargeWork?.cancel()
        if isListening {
            handsFree = true
            finishWhenQuiet()
        } else if openedByCharge { // let go too early
            openedByCharge = false
            hide()
        }
    }

    private func listen(handsFree: Bool) {
        openedByCharge = false
        quietWork?.cancel()
        speaker.stop()
        isListening = true
        self.handsFree = handsFree
        show(.listening, "")
        if let problem = listener.start() {
            isListening = false
            report(problem)
        } else if handsFree { finishWhenQuiet() }
    }

    /// The name was heard while standing by. The listener keeps going, so the whole sentence counts.
    private func woke(_ text: String) {
        guard !isListening, !isTeaching else { return }
        isListening = true
        handsFree = true
        show(.listening, text)
        finishWhenQuiet()
    }

    /// Waits for a pause after speech, or gives up if nothing is said.
    private func finishWhenQuiet() {
        quietWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isListening else { return }
            self.isListening = false
            self.state.level = 0
            self.listener.finish { [weak self] in self?.heard($0) }
        }
        quietWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (state.caption.isEmpty ? Settings.endSilence : Settings.pause), execute: work)
    }

    private func heard(_ text: String) {
        if text.isEmpty {
            if announcements.isEmpty, let job = brain.foreground { show(.thinking, job.prompt) } else { keepTalking = false; settle(after: 0) }
        } else if WakeWord.isAll(of: text) {
            listen(handsFree: true) // just the name: wait for the request
        } else if ["stop", "cancel", "stop that", "cancel that", "never mind", "nevermind"].contains(WakeWord.remainder(of: text)),
                  let job = brain.foreground ?? brain.background.last {
            brain.cancel(job)
            report("Okay, I've stopped.")
        } else {
            ask(text)
        }
    }

    /// Listens for the name whenever the assistant is not listening or speaking already.
    private func updateStandby() {
        if Settings.wakeWord, Settings.onboarded, !isListening, !isTeaching, !speaker.isSpeaking { listener.standBy() } else { listener.leaveStandby() }
    }

    /// Learns how the recogniser spells the name in this user's voice.
    private func teachName() {
        guard !isListening, !isTeaching, !speaker.isSpeaking else { return }
        isTeaching = true
        show(.listening, "Say “\(Settings.assistantName)”")
        if let problem = listener.start() {
            isTeaching = false
            return report(problem)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.listener.finish { text in
                guard let self else { return }
                self.isTeaching = false
                let heard = WakeWord.words(text)
                if heard.count < 3 || heard.split(separator: " ").count > 2 {
                    self.show(.idle, heard.isEmpty ? "I didn't hear anything. Try again." : "I heard “\(text)”. Say only my name.")
                } else {
                    if !WakeWord.isIn(heard) { Settings.store.set((Settings.heardAs + [heard]).joined(separator: ","), forKey: "heardAs") }
                    self.show(.idle, "I heard “\(text)”. I'll answer to that.")
                }
                self.settle()
            }
        }
    }

    // MARK: Answering

    private func ask(_ text: String, typed: Bool = false) {
        speaker.stop()
        if isListening { // typed while the microphone was open
            isListening = false
            listener.stop()
        }
        keepTalking = false
        if brain.background.count + (brain.foreground == nil ? 0 : 1) > 3 {
            return report("I've already got four things on the go. Let me finish one first.")
        }
        let recent = state.log.suffix(8).map { "\($0.fromUser ? "User" : "You"): \($0.text)" }.joined(separator: "\n")
        state.log.append(Entry(fromUser: true, text: text))
        show(.thinking, text, replacing: typed) // spoken words are already on screen
        let job = brain.ask(text, recent: recent) { [weak self] in self?.handle($0, $1, typed: typed) }
        stepAside(from: job, after: 15)
    }

    private func handle(_ job: Job, _ event: BrainEvent, typed: Bool) {
        switch event {
        case .session: break
        case .text(let reply):
            if job.isBackground { return } // only its final answer matters
            state.log.append(Entry(fromUser: false, text: reply))
            if isListening { return announcements.append(reply) }
            keepTalking = !typed && Settings.keepListening
            show(.speaking, reply)
            speaker.say(reply)
        case .tool(let detail):
            if !job.isBackground, !isListening, !speaker.isSpeaking { show(.thinking, detail) }
        case .done(let error):
            if job.isBackground {
                let answer = error ?? (job.answer.isEmpty ? "I've finished: \(job.prompt)" : job.answer)
                state.log.append(Entry(fromUser: false, text: answer))
                announcements.append(answer)
                if !isListening, !isTeaching, !speaker.isSpeaking, brain.foreground == nil { settle() }
            } else if let error {
                if isListening { announcements.append(error) } else { report(error) }
            } else if !isListening, !speaker.isSpeaking {
                settle()
            }
        }
    }

    /// Long jobs leave the screen and carry on in the background.
    private func stepAside(from job: Job, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.brain.foreground === job else { return }
            if self.isListening || self.speaker.isSpeaking { return self.stepAside(from: job, after: 2) }
            self.brain.moveToBackground()
            self.keepTalking = false
            self.show(.idle, "I'll carry on in the background.")
            self.settle()
        }
    }

    private func report(_ problem: String) {
        keepTalking = false
        show(.speaking, problem)
        speaker.say(problem)
    }

    /// Nothing left to say: give any waiting news, listen for a reply, or leave.
    private func settle(after delay: Double = 4) {
        if !announcements.isEmpty {
            let news = announcements.removeFirst()
            show(.speaking, news)
            return speaker.say(news)
        }
        if keepTalking { // the conversation ends when the user stays quiet
            keepTalking = false
            return listen(handsFree: true)
        }
        state.phase = .idle
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work) // time to finish reading
        updateStandby()
    }

    private func show(_ phase: Phase, _ caption: String, replacing: Bool = true) {
        hideWork?.cancel()
        state.phase = phase
        if replacing, caption != state.caption { state.captionID += 1 }
        state.caption = caption
        if !centre.isKeyWindow, !state.visible || !panel.isVisible { panel.present() }
        state.visible = true
        if phase == .speaking { listener.leaveStandby() } else { updateStandby() }
    }

    private func hide() {
        state.visible = false
        state.phase = .idle
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        updateStandby()
    }

    /// Stops what is on screen. Background tasks carry on; the command centre can cancel those.
    @objc private func stop() {
        chargeWork?.cancel()
        quietWork?.cancel()
        isListening = false
        keepTalking = false
        listener.stop()
        if let job = brain.foreground { brain.cancel(job) }
        speaker.stop()
        hide()
    }

    private func newConversation() {
        stop()
        brain.newConversation()
        state.log = []
        state.caption = ""
    }

    private func previewVoice() {
        guard brain.foreground == nil, !isListening, !isTeaching else { return }
        speaker.stop()
        let line = "Hi, I'm \(Settings.assistantName). How do I sound?"
        show(.speaking, line)
        speaker.say(line)
    }
}

func selfCheck() {
    func parse(_ provider: Provider, _ s: String) -> [BrainEvent] { provider.parse(Data(s.utf8)) }
    precondition(parse(.claude, #"{"type":"system","subtype":"init","session_id":"a"}"#) == [.session("a")])
    precondition(parse(.claude, #"{"type":"assistant","message":{"content":[{"type":"text","text":"Hi"},{"type":"tool_use","name":"Bash","input":{"description":"Open Safari"}}]}}"#)
        == [.text("Hi"), .tool("Open Safari")])
    precondition(parse(.claude, #"{"type":"assistant","error":"x","message":{"content":[{"type":"text","text":"Not logged in"}]}}"#) == [])
    precondition(parse(.claude, #"{"type":"result","is_error":false,"result":"Hi"}"#) == [.done(error: nil)])
    precondition(parse(.claude, #"{"type":"result","is_error":true,"result":"boom"}"#) == [.done(error: "boom")])
    precondition(parse(.claude, "not json") == [])
    precondition(parse(.chatgpt, #"{"type":"thread.started","thread_id":"b"}"#) == [.session("b")])
    precondition(parse(.chatgpt, #"{"type":"item.completed","item":{"id":"1","type":"agent_message","text":"Hi"}}"#) == [.text("Hi")])
    precondition(parse(.chatgpt, #"{"type":"item.started","item":{"id":"1","type":"command_execution","command":"ls"}}"#) == [.tool("Running a command")])
    precondition(parse(.chatgpt, #"{"type":"turn.completed","usage":{}}"#) == [.done(error: nil)])
    precondition(parse(.chatgpt, #"{"type":"error","message":"Reconnecting... 2/5 (stream closed)"}"#) == [])
    precondition(parse(.chatgpt, #"{"type":"turn.failed","error":{"message":"boom"}}"#) == [.done(error: "boom")])
    if case .done(let error?)? = parse(.chatgpt, #"{"type":"error","message":"unexpected status 401 Unauthorized"}"#).first {
        precondition(error.contains("sign in to ChatGPT"))
    } else { preconditionFailure() }
    precondition(Provider.quoted("a/b \"c\"\n") == #""a/b \"c\"\n""#)

    precondition(WakeWord.isIn("What's the weather like, Eris?", name: "Eris", learned: []))
    precondition(WakeWord.isIn("Iris, open Notes", name: "Eris", learned: []))
    precondition(!WakeWord.isIn("I flew to Paris with Eric", name: "Eris", learned: []))
    precondition(!WakeWord.isIn("Iris, open Notes", name: "Friday", learned: []))
    precondition(WakeWord.isIn("hey my man do it", name: "Maimun", learned: ["my man"]))
    precondition(WakeWord.isAll(of: "Hey, Eris!", name: "Eris", learned: []) && !WakeWord.isAll(of: "Eris stop", name: "Eris", learned: []))
    precondition(WakeWord.remainder(of: "Eris, stop that.", name: "Eris", learned: []) == "stop that")

    var t = Transcript()
    for s in ["open", "open the notes app", "and", "and write hello"] { t.update(s) }
    precondition(t.text == "open the notes app and write hello")
    t.update("Open the notes app and write hello.")
    precondition(t.text == "Open the notes app and write hello.")

    var g = HoldGesture()
    precondition(g.update(isDown: true, interrupted: false) == .arm && g.update(isDown: true, interrupted: false) == .none)
    precondition(g.update(isDown: false, interrupted: false) == .release && g.update(isDown: false, interrupted: false) == .none)
    precondition(g.update(isDown: true, interrupted: false) == .arm && g.update(isDown: true, interrupted: true) == .release)
    precondition(g.update(isDown: true, interrupted: false) == .none) // still held after typing: wait for a fresh press
    precondition(OrbRenderer(state: OrbState()) != nil, "the orb shader did not compile")
    print("self-check passed")
}

signal(SIGPIPE, SIG_IGN) // a helper that quits early must not take the app with it
setvbuf(stdout, nil, _IOLBF, 0)
let delegate = AppDelegate()
let app = NSApplication.shared
if CommandLine.arguments.contains("--self-check") {
    selfCheck()
} else if let i = CommandLine.arguments.firstIndex(of: "--hear"), i + 1 < CommandLine.arguments.count {
    // `open -W -o out.txt Eris.app --args --hear speech.wav` shows what the wake word makes of a recording.
    let listener = Listener()
    listener.onWake = { print("woke:", $0) }
    listener.onText = { print("text:", $0) }
    try listener.rehearse(URL(fileURLWithPath: CommandLine.arguments[i + 1])) { exit(0) }
    app.run()
} else {
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}

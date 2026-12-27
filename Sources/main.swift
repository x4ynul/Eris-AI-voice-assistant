import Network
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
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
    private var teachWork: DispatchWorkItem?
    private var isTeaching: Bool { teachWork != nil }
    private var deepNext = false // "deep dive" was said on its own, so the request is still to come
    private var wasInterrupted = false // the user started talking over an answer
    private let network = NWPathMonitor()
    private var quitSignal: DispatchSourceSignal?
    private var handsFree = false
    private var wasCalled = false // by name, not with the key or in the course of a conversation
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
                send: { [weak self] in self?.typed($0) ?? false },
                preview: { [weak self] in self?.previewVoice() },
                previewOrb: { [weak self] in self?.previewOrb() },
                teach: { [weak self] in self?.teachName() },
                cancel: { [weak self] in self?.brain.cancel($0) },
                newConversation: { [weak self] in self?.newConversation() },
                begin: { [weak self] in self?.begin() })))
        window.center()
        window.setFrameAutosaveName("CommandCentre")
        return window
    }()
    private lazy var panel = OrbPanel(state: state) { [weak self] in self?.stop() }
    private lazy var pane = SilentPanel(state: state) { [weak self] in self?.stop() }
    private var popUp: PopUp { isSilent ? pane : panel }
    private var isSilent = false
    private lazy var silentButton: SilentButtonPanel = {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Command Centre", action: #selector(openCentre), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Leave Silent Mode", action: #selector(toggleSilent), keyEquivalent: "").target = self
        return SilentButtonPanel(state: state, menu: menu) { [weak self] in
            guard let self else { return }
            if self.state.phase == .idle || self.isReading { self.listen(handsFree: true) } else { self.stop() }
        }
    }()

    // MARK: Starting up

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "circle.hexagongrid.circle", accessibilityDescription: "Eris")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Command Centre", action: #selector(openCentre), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Hold ⌥ to talk", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Stop", action: #selector(stop), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Silent Mode", action: #selector(toggleSilent), keyEquivalent: "").target = self
        menu.delegate = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        NSApp.mainMenu = mainMenu()

        speaker.onIdle = { [weak self] in
            guard let self else { return }
            if self.brain.foreground != nil { self.state.phase = .thinking; self.updateStandby() } else { self.settle() }
        }
        speaker.onFailure = { [weak self] in
            guard let self else { return }
            self.state.log.append(Entry(fromUser: false, text: "My voice isn't working, so I'll show my answers instead. Running the install command again should fix it."))
        }
        network.start(queue: .main)
        // The installer and a shutdown end the app this way. Quit properly, or a running AI would carry on unseen.
        signal(SIGTERM, SIG_IGN)
        quitSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        quitSignal?.setEventHandler { NSApp.terminate(nil) }
        quitSignal?.resume()
        speaker.onLevel = { [weak self] in self?.state.level = $0 }
        listener.onText = { [weak self] in
            guard let self, self.isListening else { return }
            self.state.caption = $0
            if self.handsFree { self.finishWhenQuiet() }
        }
        listener.onLevel = { [weak self] in if self?.isListening == true { self?.state.level = $0 } }
        listener.onWake = { [weak self] in self?.woke($0) }
        listener.onReady = { [weak self] in self?.updateStandby() }
        brain.onBackgroundChange = { [weak self] in self?.state.tasks = self?.brain.background ?? [] }
        brain.onMemoryChange = { [weak self] in self?.state.notes = Memory.all() }
        _ = Settings.store // loading it posts the notification below, which would read it again and deadlock
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.state.objectWillChange.send() // the orb's colour is a setting
            self?.updateStandby()
            self?.applySilent()
        }
        applySilent()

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

    func windowDidBecomeKey(_ notification: Notification) { popUp.orderOut(nil) } // one orb at a time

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

    // MARK: Silent mode

    @objc private func toggleSilent() { Settings.store.set(!Settings.silentMode, forKey: "silentMode") }

    func menuNeedsUpdate(_ menu: NSMenu) { menu.items.first { $0.action == #selector(toggleSilent) }?.state = isSilent ? .on : .off }

    /// The setting can change from the menu, the command centre or by voice, so they all end up here.
    private func applySilent() {
        let isWanted = Settings.silentMode && Settings.onboarded
        guard isWanted != isSilent else { return }
        let wasVisible = state.visible
        speaker.stop()
        keepTalking = false
        popUp.orderOut(nil)
        isSilent = isWanted
        if isSilent { silentButton.present() } else { silentButton.orderOut(nil) }
        if isListening || isTeaching || brain.foreground != nil { // carry on in the other pop-up
            if wasVisible, !centre.isKeyWindow { popUp.present() }
        } else {
            show(.idle, isSilent ? "Silent mode is on. Click the button\(Settings.wakeWord ? " or say my name" : "") to talk." : "Silent mode is off.")
            settle(after: 3)
        }
    }

    /// An answer is on screen in silent mode, which nobody is speaking.
    private var isReading: Bool { isSilent && speaker.isSpeaking && brain.foreground == nil }

    // MARK: Listening

    /// The key is being held. Show the orb powering up, then listen.
    private func armed() {
        let charge = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.warm()
            if !self.state.visible {
                self.openedByCharge = true
                self.show(.idle, "")
            }
            if self.isSilent || !self.speaker.isSpeaking { self.listener.arm() } // after show(), which may leave standby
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
        } else {
            updateStandby() // closes a microphone that was opened ahead
        }
    }

    private func listen(handsFree: Bool) {
        openedByCharge = false
        quietWork?.cancel()
        stopTeaching()
        wasInterrupted = speaker.isSpeaking
        speaker.stop()
        wasCalled = false
        isListening = true
        self.handsFree = handsFree
        let problem = listener.start(isFresh: wasInterrupted && !isSilent) // before the orb says that it is listening
        show(.listening, "")
        warm()
        if let problem {
            isListening = false
            report(problem)
        } else if handsFree { finishWhenQuiet() }
    }

    /// The name was heard while standing by. The listener keeps going, so the whole sentence counts.
    private func woke(_ text: String) {
        guard !isListening, !isTeaching else { return }
        speaker.stop() // in silent mode an answer may still be on screen
        warm()
        wasCalled = true
        wasInterrupted = false
        isListening = true
        handsFree = true
        show(.listening, text)
        finishWhenQuiet()
    }

    /// Gets the AI and the voice ready while the user is still talking.
    private func warm() {
        brain.warm()
        if !isSilent { speaker.warm() }
    }

    /// Waits for a pause after speech, or gives up if nothing is said.
    private func finishWhenQuiet() {
        let wait = state.caption.isEmpty ? Settings.endSilence : Settings.pause
        finishWhenQuiet(after: wait, wait: wait, patience: 5)
    }

    /// `patience` is for a voice without new words: recognition can lag, but music would keep it waiting for ever.
    private func finishWhenQuiet(after delay: Double, wait: Double, patience: Double) {
        quietWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isListening else { return }
            let more = min(wait - self.listener.quiet, patience)
            if more > 0.05 { return self.finishWhenQuiet(after: more, wait: wait, patience: patience - more) }
            self.isListening = false
            self.state.level = 0
            if !self.state.caption.isEmpty { self.state.phase = .thinking }
            self.listener.finish { [weak self] in self?.heard($0) }
        }
        quietWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func heard(_ transcript: String) {
        let text = wasCalled ? WakeWord.corrected(transcript) : transcript
        if text.isEmpty {
            deepNext = false
            if announcements.isEmpty, let job = brain.foreground { show(.thinking, job.prompt) } else { keepTalking = false; settle(after: 0) }
        } else if WakeWord.isAll(of: text) {
            listen(handsFree: true) // just the name: wait for the request
        } else if silent(text) || halt(text) {
            return
        } else if Brain.isOnlyDeepDive(text) {
            deepNext = true
            show(.speaking, "Deep dive it is. What should I look into?")
            speaker.say(state.caption)
            keepTalking = !isSilent
        } else {
            ask(text)
        }
    }

    private func typed(_ text: String) -> Bool {
        wasInterrupted = speaker.isSpeaking
        if Halt(text) != nil { speaker.stop() }
        return silent(text) || halt(text) || ask(text, typed: true)
    }

    /// "Turn on silent mode", handled here because the AI can't.
    private func silent(_ text: String) -> Bool {
        guard let isWanted = Silent.wanted(by: text) else { return false }
        if isWanted == isSilent {
            fallSilent()
            show(brain.foreground == nil ? .idle : .thinking, isSilent ? "Silent mode is already on. Say “turn off \(Settings.silentPhrase)” to leave it." : "Silent mode is already off.")
            if brain.foreground == nil { settle(after: 3) }
        } else {
            brain.moveToBackground() // whatever it was doing may finish
            Settings.store.set(isWanted, forKey: "silentMode")
        }
        return true
    }

    /// Handles "stop", "never mind" and "cancel…". Background work only ends if the user clearly means it.
    private func halt(_ text: String) -> Bool {
        guard let halt = Halt(text) else { return false }
        var job = brain.foreground
        if case .cancel(let words) = halt {
            if !words.isEmpty {
                let wanted = Set(words.split(separator: " "))
                job = (brain.background + [brain.foreground].compactMap { $0 }).last { wanted.isSubset(of: Set(WakeWord.words($0.prompt).split(separator: " "))) }
                if job == nil { return false } // "cancel my meeting" is for the AI
            } else if job == nil, !wasInterrupted { job = brain.background.last }
        }
        keepTalking = false
        deepNext = false
        if let job {
            let wasInBackground = job.isBackground
            brain.cancel(job)
            if wasInBackground {
                report("Okay, I've cancelled this one: \(job.prompt)")
                return true
            }
        }
        announcements = [] // "stop" means quiet; they are in the conversation
        settle(after: 0)
        return true
    }

    /// Listens for the name whenever the assistant is not listening or speaking already.
    private func updateStandby() {
        if Settings.wakeWord, Settings.onboarded, !isListening, !isTeaching, isSilent || !speaker.isSpeaking { listener.standBy() } else { listener.leaveStandby() }
    }

    /// Learns how the recogniser spells the name in this user's voice.
    private func teachName() {
        guard !isListening, !isTeaching, !speaker.isSpeaking else { return }
        let work = DispatchWorkItem { [weak self] in self?.learnName() }
        teachWork = work
        show(.listening, "Say “\(Settings.assistantName)”")
        if let problem = listener.start() {
            teachWork = nil
            return report(problem)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func learnName() {
        listener.finish { [weak self] text in
            guard let self else { return }
            self.teachWork = nil
            let heard = WakeWord.words(text)
            if heard.count < 3 || heard.split(separator: " ").count > 2 {
                self.show(.idle, heard.isEmpty ? "I didn't hear anything. Try again." : "I heard “\(text)”. Say only my name.")
            } else {
                if !WakeWord.isIn(heard) { Settings.learn(heard) }
                self.show(.idle, "I heard “\(text)”. I'll answer to that.")
            }
            self.settle()
        }
    }

    private func stopTeaching() {
        teachWork?.cancel()
        teachWork = nil
    }

    // MARK: Answering

    /// Stops speaking and listening, because something was typed.
    private func fallSilent() {
        speaker.stop()
        if isTeaching {
            stopTeaching()
            listener.stop()
        }
        if isListening { // typed while the microphone was open
            isListening = false
            listener.stop()
        }
        keepTalking = false
    }

    /// Returns false if the request was turned down.
    @discardableResult
    private func ask(_ text: String, typed: Bool = false) -> Bool {
        fallSilent()
        if brain.background.count + (brain.foreground == nil ? 0 : 1) > 3 {
            return refuse(text, typed, "I've already got four things on the go. Let me finish one first.")
        }
        if Settings.provider != .local, network.currentPath.status == .unsatisfied {
            return refuse(text, typed, "I can't reach the internet right now.")
        }
        if !isSilent { speaker.warm() }
        let recent = state.log.suffix(8).map { "\($0.fromUser ? "User" : "You"): \($0.text.prefix(500))" }.joined(separator: "\n")
        state.log.append(Entry(fromUser: true, text: text))
        let deep = Settings.deepDive || deepNext || Brain.asksForDeepDive(text)
        deepNext = false
        state.isDeep = deep
        show(.thinking, text, replacing: typed) // spoken words are already on screen
        let job = brain.ask(text, recent: recent, deep: deep) { [weak self] in self?.handle($0, $1, typed: typed) }
        stepAside(from: job, after: 15)
        return true
    }

    private func refuse(_ text: String, _ typed: Bool, _ reason: String) -> Bool {
        if !typed { state.log += [Entry(fromUser: true, text: text), Entry(fromUser: false, text: reason)] } // typed words stay in the text box
        report(reason)
        return false
    }

    private func handle(_ job: Job, _ event: BrainEvent, typed: Bool) {
        switch event {
        case .session: break
        case .delta(let words):
            job.streamed += words
            if !job.isBackground, !isListening { speak(job, typed: typed) }
        case .text(let reply):
            defer { (job.streamed, job.spoken) = ("", 0) }
            if job.isBackground { return } // only its final answer matters
            if job.streamed.isEmpty { job.streamed = reply }
            guard reply.contains(where: { !$0.isWhitespace }) else { return } // it only saved a note
            state.log.append(Entry(fromUser: false, text: reply))
            if !isListening { return speak(job, typed: typed, isComplete: true) }
            let unsaid = String(Memory.visible(job.streamed, isComplete: true).dropFirst(job.spoken))
            if unsaid.contains(where: \.isLetter) { announcements.append(unsaid) }
        case .tool(let detail):
            // Only long work shows its steps.
            if !job.isBackground, !isListening, !speaker.isSpeaking, Date().timeIntervalSince(job.started) > 8 { show(.thinking, detail) }
        case .done(let error):
            if job.isBackground, job.isQuiet, job.answer.isEmpty, error == nil {
                state.log.append(Entry(fromUser: false, text: "Done: \(job.prompt)"))
            } else if job.isBackground {
                let answer = error ?? (job.answer.isEmpty ? "I've finished: \(job.prompt)" : job.answer)
                state.log.append(Entry(fromUser: false, text: answer))
                announcements.append(answer)
                if !isListening, !isTeaching, !speaker.isSpeaking, brain.foreground == nil {
                    settle()
                    keepTalking = job.isResumed && !typed && Settings.keepListening && !isSilent // it may have asked something
                }
            } else if let error {
                state.log.append(Entry(fromUser: false, text: error))
                if isListening { announcements.append(error) } else { report(error) }
            } else if job.isQuiet, job.answer.isEmpty { // a simple command: doing it was the answer
                state.log.append(Entry(fromUser: false, text: "Done."))
                guard !isListening else { return }
                keepTalking = !typed && Settings.keepListening && !isSilent
                show(.idle, "Done")
                settle(after: 1.2)
            } else if job.answer.isEmpty, !isListening {
                state.log.append(Entry(fromUser: false, text: "Got it.")) // it only saved a note
                report("Got it.")
            } else if !isListening, !speaker.isSpeaking {
                settle()
            }
        }
    }

    /// Says the sentences that have arrived, without waiting for the rest of the reply.
    private func speak(_ job: Job, typed: Bool, isComplete: Bool = false) {
        let reply = Memory.visible(job.streamed, isComplete: isComplete)
        let end = isComplete ? reply.count : completeSentences(reply)
        guard end > job.spoken else { return }
        let new = String(reply.prefix(end).dropFirst(job.spoken))
        keepTalking = !typed && Settings.keepListening && !isSilent
        show(.speaking, reply.prefix(end).filter { !"*`".contains($0) }.trimmingCharacters(in: .whitespacesAndNewlines), replacing: job.spoken == 0)
        job.spoken = end
        speaker.say(new)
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
        if !centre.isKeyWindow, !state.visible || !popUp.isVisible { popUp.present() }
        state.visible = true
        if phase == .speaking, !isSilent { listener.leaveStandby() } else { updateStandby() }
    }

    private func hide(atOnce: Bool = false) {
        if !atOnce, popUp.isBusy, state.visible { return settle(after: 1.5) } // being moved or read
        state.visible = false
        state.phase = .idle
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.popUp.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        updateStandby()
    }

    /// Stops what is on screen. Background tasks carry on; the command centre can cancel those.
    @objc private func stop() {
        chargeWork?.cancel()
        quietWork?.cancel()
        stopTeaching()
        deepNext = false
        isListening = false
        keepTalking = false
        announcements = []
        listener.stop()
        if let job = brain.foreground { brain.cancel(job) }
        speaker.stop()
        hide(atOnce: true)
    }

    private func newConversation() {
        stop()
        brain.newConversation()
        state.log = []
        state.caption = ""
    }

    /// Shows the pop-up for a moment while its size or position is being changed.
    private func previewOrb() {
        guard state.phase == .idle, !isSilent else { return }
        panel.present()
        state.visible = true
        settle(after: 2)
    }

    private func previewVoice() {
        guard brain.foreground == nil, !isListening, !isTeaching else { return }
        speaker.stop()
        let line = "Hi, I'm \(Settings.assistantName). How do I sound?"
        show(.speaking, line)
        speaker.say(line)
    }
}

/// How many characters at the start of a growing reply are finished sentences.
func completeSentences(_ text: String) -> Int {
    text.ranges(of: #/[.!?]["”’)]*\s/#).last.map { text.distance(from: text.startIndex, to: $0.upperBound) } ?? 0
}

func selfCheck() {
    func parse(_ provider: Provider, _ s: String) -> [BrainEvent] { provider.parse(Data(s.utf8)) }
    precondition(parse(.claude, #"{"type":"system","subtype":"init","session_id":"a"}"#) == [.session("a")])
    precondition(parse(.claude, #"{"type":"assistant","message":{"content":[{"type":"text","text":"Hi"},{"type":"tool_use","name":"Bash","input":{"description":"Open Safari"}}]}}"#)
        == [.text("Hi"), .tool("Open Safari")])
    precondition(parse(.claude, #"{"type":"assistant","error":"x","message":{"content":[{"type":"text","text":"Not logged in"}]}}"#) == [])
    precondition(parse(.claude, #"{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}}"#) == [.delta("Hi")])
    precondition(completeSentences("It's 3.5 miles") == 0 && completeSentences("Hi. How are") == 4 && completeSentences("Hi.") == 0)
    precondition(parse(.claude, #"{"type":"result","is_error":false,"result":"Hi"}"#) == [.done(error: nil)])
    precondition(parse(.claude, #"{"type":"result","is_error":true,"result":"boom"}"#) == [.done(error: "boom")])
    precondition(parse(.claude, "not json") == [])
    for yes in ["Eris, do a deep-dive on batteries", "Deep dive into electric bikes", "Give me a deep dive on that", "compare these two phones, deep dive", "I want a deep dive"] {
        precondition(Brain.asksForDeepDive(yes), yes)
    }
    for no in ["dive deep into the sea", "Don't do a deep dive, just a quick answer", "What is a deep dive?", "Book a deep dive in the Red Sea", "no need for a deep dive on this"] {
        precondition(!Brain.asksForDeepDive(no), no)
    }
    func halt(_ text: String) -> Halt? { Halt(text, name: "Eris", learned: []) }
    precondition(halt("Eris, please stop") == .quiet && halt("Never mind.") == .quiet && halt("That's enough") == .quiet)
    precondition(halt("cancel that") == .cancel("") && halt("Stop it") == .cancel("") && halt("cancel the research task") == .cancel("research"))
    precondition(halt("What's the next stop?") == nil && halt("open Notes") == nil)
    precondition(parse(.claude, #"{"type":"result","is_error":true,"result":"API Error: 529 {\"type\":\"error\"}"}"#) == [.done(error: "Claude is overloaded right now. Try again in a minute.")])
    for reply in ["Lovely name. <remember name=\"Rex\" also=\"my dog\">Border collie.</remember>", "Lovely name. <rem", "Lovely name. <remember name=\"Rex\">Bord", "Lovely name. <forget name=\"Rex\"/>"] {
        precondition(Memory.visible(reply) == "Lovely name. ", reply)
    }
    precondition(!Note(name: "A").isMentioned(in: "what a day"))
    precondition(Note(name: "Tax files").isMentioned(in: "where's my tax file") && Note(name: "C++").isMentioned(in: "learn c++") && Note(name: "東京").isMentioned(in: "東京の天気"))
    precondition(Memory.visible("Hi.\n<remember name=\"X\">no end\nBye.", isComplete: true) == "Hi.\n\nBye.")
    precondition(Memory.visible("Hi. <Remember name=\"X\"/>There. <forget name=\"Rex\">Rex</forget>") == "Hi. There. ")
    precondition(Memory.parse("# Rex\r\nAlso: my dog\r\n\r\nCollie.\r\n", name: "x") == Note(name: "Rex", also: ["my dog"], facts: "Collie."))
    precondition(Memory.visible("2 < 3") == "2 < 3")
    func silent(_ text: String, _ phrase: String = "silent mode") -> Bool? { Silent.wanted(by: text, phrase: phrase, name: "Eris", learned: []) }
    for yes in ["Eris, silent mode", "Turn on silent mode, please.", "go into silence mode", "I want silent mode", "I'd like silent mode", "turn silent mode back on", "turn on silent mood", "Can you switch to silent mode?", "put yourself in silent mode", "turn on the silent mode right now", "go silent"] { precondition(silent(yes) == true, yes) }
    for no in ["Turn silent mode off", "turn of silent mode", "Eris, exit silent mode", "get out of silent mode", "cancel silent mode", "switch back from silent mode", "turn off the silent mode, thanks", "stop silent mode", "I'm done with silent mode"] { precondition(silent(no) == false, no) }
    for other in ["What is silent mode?", "don't turn on silent mode", "put my phone in silent mode", "put it in silent mode", "can I use silent mode", "can you use silent mode", "would you like silent mode", "silent", "open Notes"] { precondition(silent(other) == nil, other) }
    precondition(silent("Eris, go dark", "go dark") == true && silent("turn off go dark", "go dark") == false && silent("stop go dark", "go dark") == false && silent("silent mode", "go dark") == true && silent("why did it go dark", "go dark") == nil)
    precondition(silent("open notes", "notes") == nil && silent("stop the music", "music") == nil && silent("turn off silent mode", "silent") == false && silent("hush", "Eris hush") == true)
    for good in ["Library mode", "go dark", "whisper", "Eris hush", "silent mood lighting", "silent", "Café Mode", "don't speak"] { precondition(Silent.allows(good), good) }
    for bad in ["stop", "a", "", "Eris", "open", "read", "turn off", "thank you", "yes", "deep dive", "what", "please", "music", "lights", "scroll down", "quiet again", "hush now"] { precondition(!Silent.allows(bad), bad) }
    precondition(corrected("Paris silent mode") == "Eris, silent mode" && corrected("Where is the silent mode") == "Where is the silent mode")
    precondition(Memory.visible("<quiet/>", isComplete: true).isEmpty && Memory.visible("`<quiet/>`.", isComplete: true).isEmpty && Memory.visible("<quiet>Done</quiet>", isComplete: true).isEmpty && Memory.visible("Nine. <quiet", isComplete: true) == "Nine. " && Memory.visible("<quiet/>.\n").isEmpty && Memory.visible("<qui").isEmpty && Memory.visible("Hi. <quiet/>") == "Hi. ")
    func corrected(_ text: String) -> String { WakeWord.corrected(text, name: "Eris", learned: []) }
    precondition(corrected("Where is scroll down a bit?") == "Eris, scroll down a bit?" && corrected("Hey Siri, what's the weather?") == "Eris, what's the weather?" )
    var heard = Transcript(); heard.update("Set a timer for five minutes"); heard.keep(); heard.update("set a timer for ten minutes too")
    precondition(heard.text == "Set a timer for five minutes set a timer for ten minutes too")
    for other in ["Paris.", "Paris would be nice", "Eric will be late", "Where is my phone?", "Here is what I think", "Paris is lovely", "Eric opened it", "Here is", "Eris, open Notes"] { precondition(corrected(other) == other, other) }
    let rex = Note(name: "Rex", also: ["my dog"], facts: "Border collie. Vet: [[Park Vet]].")
    precondition(Memory.parse(Memory.text(rex), name: "x") == rex && rex.links == ["park vet"])
    precondition(rex.isMentioned(in: "How old is my dog?") && !rex.isMentioned(in: "rexona"))
    precondition(NoteMap.edges([rex, Note(name: "Park Vet")]).count == 1 && NoteMap([rex, Note(name: "Park Vet")]).places.count == 2)
    precondition(!isSpeakable("日本の首都は東京です。") && isSpeakable("Café in Tokyo (東京) costs £3") && isSpeakable("42"))
    precondition(Brain.isOnlyDeepDive("Eris, do a deep dive.") && !Brain.isOnlyDeepDive("deep dive on that"))
    precondition(Provider.claude.arguments(persona: "", deep: true).contains("opus"))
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
    precondition(WakeWord.isIn("Hello Zoe", name: "Zoë", learned: []) && WakeWord.isIn("Jarvis, hi", name: "J.A.R.V.I.S.", learned: []))
    precondition(WakeWord.isAll(of: "Hey, Eris!", name: "Eris", learned: []) && !WakeWord.isAll(of: "Eris stop", name: "Eris", learned: []))
    precondition(WakeWord.remainder(of: "Eris, stop that.", name: "Eris", learned: []) == "stop that")

    var t = Transcript()
    for s in ["open", "open the notes app", "and", "and write hello"] { t.update(s) }
    precondition(t.text == "open the notes app and write hello")
    t.update("Open the notes app and write hello.")
    precondition(t.text == "Open the notes app and write hello.")
    t.keep()
    t.update("then save it")
    precondition(t.text == "Open the notes app and write hello. then save it")
    precondition(wordPieces("hi https://example.com/a/long/path").map(\.text).joined() == "hihttps://example.com/a/long/path")
    precondition(wordPieces("hi there").allSatisfy { !$0.isJoined } && wordPieces(String(repeating: "あ", count: 25)).map(\.isJoined) == [false, true, true])

    var g = HoldGesture()
    precondition(g.update(isDown: true, interrupted: false) == .arm && g.update(isDown: true, interrupted: false) == .none)
    precondition(g.update(isDown: false, interrupted: false) == .release && g.update(isDown: false, interrupted: false) == .none)
    precondition(g.update(isDown: true, interrupted: false) == .arm && g.update(isDown: true, interrupted: true) == .release)
    precondition(g.update(isDown: true, interrupted: false) == .none) // still held after typing: wait for a fresh press

    let screen = CGRect(x: 100, y: 50, width: 1400, height: 800)
    for place in [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0.3), CGPoint(x: 1, y: 1)] {
        let layout = OrbLayout(place: place, orb: 240, in: screen)
        precondition(screen.contains(layout.frame), "the pop-up leaves the screen")
        let back = OrbLayout.place(of: layout.centre(at: layout.frame.origin), orb: 240, in: screen)
        precondition(hypot(back.x - place.x, back.y - place.y) < 0.001, "the orb moves when it is let go")
    }
    precondition(OrbColor.hex(OrbColor.color("8A5CFF")!) == "8A5CFF" && OrbColor.tint("") == nil && OrbColor.tint("000000") != nil)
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

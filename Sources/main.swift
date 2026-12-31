import Combine
import EventKit
import Network
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let state = OrbState()
    let brain = Brain()
    private let listener = Listener()
    private let speaker = Speaker()
    private var statusItem: NSStatusItem?
    private var hideWork: DispatchWorkItem?
    private var chargeWork: DispatchWorkItem?
    private var quietWork: DispatchWorkItem?
    private var openedByCharge = false
    private var isStopping = false
    private var asked: Approval? { didSet { state.asked = asked } } // the one on screen
    private var isListening = false
    private var teachWork: DispatchWorkItem?
    private var isTeaching: Bool { teachWork != nil }
    private let timers = Timers()
    private lazy var worker = Worker(brain, timers)
    private let triggers = Triggers()
    private var reminds = Settings.remindsDeadlines, isReady = false, noted: AnyCancellable?
    private var rings: [String] = [] // timers that went off; unlike other news, "stop" doesn't drop them
    var looking = 0 // changes when a picture that is still being taken is no longer wanted
    var rewriting: Job?, found: Fault.Spot? // the text the user selected; where an error was seen
    private var wasInterrupted = false // the user started talking over an answer
    private let network = NWPathMonitor()
    private var quitSignal: DispatchSourceSignal?
    private var handsFree = false
    private var wasCalled = false // by name, not with the key or in the course of a conversation
    private var keepTalking = false
    private var aloud: [String: String] = [:] // what to say for an announcement instead of its text. Empty: nothing
    private var choices = Moments.choices
    private var calendarStore: EKEventStore? // only while Eris tells of events
    private var coming: [Moments.Event] = [], told: Set<String> = [], readOn = ""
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
        window.backgroundColor = themed(.black, NSColor(backdrop))
        window.appearance = Settings.appearance.window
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
                dictate: { [weak self] in self?.dictate($0) },
                cancel: { [weak self] in self?.brain.cancel($0) },
                newConversation: { [weak self] in self?.newConversation() },
                open: { [weak self] in self?.open($0) },
                begin: { [weak self] in self?.begin() },
                answer: { [weak self] in self?.answer($0, for: $1) },
                setPrivate: { [weak self] in self?.setPrivate($0) },
                run: { [weak self] in self?.run($0, [:], heard: $0.skill.name, typed: true) },
                held: { [weak self] in self?.chose($1, for: $0) },
                wake: { [weak self] in self?.openCentre() },
                hasVoice: { [weak self] in self?.speaker.isLoaded == true },
                file: { [weak self] in self?.open($0, inFolder: $1, heard: "The list of files") })))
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
        Lookup.cleanUp() // after a crash
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "circle.hexagongrid.circle", accessibilityDescription: "Eris")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Command Centre", action: #selector(openCentre), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Hold ⌥ to talk", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let halt = menu.addItem(withTitle: "Stop Everything", action: #selector(stopEverything), keyEquivalent: "\u{1b}")
        (halt.target, halt.keyEquivalentModifierMask) = (self, [.control, .command])
        menu.addItem(withTitle: "Silent Mode", action: #selector(toggleSilent), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Private Session", action: #selector(togglePrivate), keyEquivalent: "").target = self
        menu.delegate = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        NSApp.mainMenu = mainMenu()

        speaker.onStart = { [weak self] in MicrophoneTest.shared.stop(); self?.updateStandby() } // from now on it may hear itself
        MicrophoneTest.shared.mayStart = { [weak self] in
            guard let self, !self.isListening, !self.isTeaching, !self.listener.isFinishing, !self.speaker.isSpeaking else { return false }
            self.chargeWork?.cancel()
            self.listener.leaveStandby()
            return true
        }
        MicrophoneTest.shared.onEnd = { [weak self] in self?.updateStandby() }
        speaker.onIdle = { [weak self] in
            guard let self else { return }
            if self.state.phase == .asking || self.askForConsent() { return self.updateStandby() }
            if self.speaker.isAnswering { self.keepTalking = false; return self.listen(handsFree: true) }
            if self.brain.foreground != nil { self.state.phase = .thinking; self.updateStandby() } else { self.settle() }
        }
        speaker.onFailure = { [weak self] in
            Log.add("the voice failed")
            guard let self else { return }
            self.state.log.append(Entry(fromUser: false, text: "My voice isn't working, so I'll show my answers instead. Running the install command again should fix it."))
        }
        StopKey.start { [weak self] in
            guard let self else { return }
            let hadTasks = !self.brain.background.isEmpty // then it says what it stopped
            self.stopEverything()
            guard !hadTasks else { return }
            self.show(.idle, "Stopped.")
            self.settle(after: 3)
        }
        ReachKey.start { [weak self] in
            self?.openCentre()
            self?.state.showsPalette = true
        }
        Notices.isSeen = { [weak self] in self.map { $0.centre.isVisible && !$0.centre.isMiniaturized && $0.centre.occlusionState.contains(.visible) } ?? true }
        Notices.start { [weak self] in self?.openCentre() }
        DispatchQueue.global(qos: .utility).async { if !Guard.boxHolds { Log.add("the box does not hold") } }
        network.pathUpdateHandler = { [weak self] in if $0.status == .satisfied { self?.checkAI() } } // also once at the start
        network.start(queue: .main)
        brain.isOffline = { [network] in network.currentPath.status == .unsatisfied }
        Health.onChange = { [weak self] in self?.showHealth() }
        Updates.start { [weak self] in self?.state.update = $0 }
        // The installer and a shutdown end the app this way. Quit properly, or a running AI would carry on unseen.
        signal(SIGTERM, SIG_IGN)
        quitSignal = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        quitSignal?.setEventHandler { NSApp.terminate(nil) }
        quitSignal?.resume()
        speaker.onLevel = { [weak self] in
            if $0 > 0 { Diagnostics.reached("voice", isEnd: true) }
            self?.state.level = $0
        }
        listener.onText = { [weak self] in
            guard let self, self.isListening else { return }
            self.state.caption = $0
            if self.handsFree { self.finishWhenQuiet() }
        }
        listener.onLevel = { [weak self] in if self?.isListening == true { self?.state.level = $0 } }
        listener.onWake = { [weak self] in self?.woke($0) }
        listener.onInterrupt = { [weak self] in self?.woke($0, isInterrupting: true) }
        listener.saying = { [weak self] in self?.speaker.saying ?? "" }
        listener.onReady = { [weak self] in self?.updateStandby() }
        Quick.showCentre = { [weak self] in
            guard let self else { return }
            if $0 { self.openCentre() } else { _ = self.windowShouldClose(self.centre) }
        }
        timers.onRing = { [weak self] in self?.ring($0) }
        beginSkills()
        brain.onBackgroundChange = { [weak self] in self?.state.tasks = self?.brain.background.filter { $0.parent == nil } ?? [] }
        brain.onApprovalsChange = { [weak self] in
            if let self { self.state.waiting = self.brain.approvals.count }
            // Answered, cancelled or too late: go on with what was happening.
            guard let self, !self.isStopping, self.state.phase == .asking, self.brain.asking !== self.asked else { return }
            self.state.isConfirming = false
            self.speaker.stop()
            if let job = self.brain.foreground, self.brain.asking == nil { self.show(.thinking, job.prompt) } else { self.settle(after: 0) }
        }
        Activity.onChange = { [weak self] in self?.state.acts = Activity.all }
        Activity.onChange()
        Activity.onChange = { [weak self] in self?.state.acts = Activity.all; Tour.saw(Activity.all.last) }
        Checkup.shared.own = { [weak self] in (self?.speaker.hasFailed ?? false, self?.brain.isOffline() ?? false) }
        Activity.onTakeBack = { [weak self] in self?.brain.onMemoryChange() }
        Activity.tidy()
        Grants.onChange = { [weak self] in self?.state.grants = Grants.all }
        Grants.onChange()
        Connections.onChange = Use.tidy
        Talks.onChange = { [weak self] in self?.state.talks = Talks.all }
        Talks.onChange()
        Talks.onFailure = { [weak self] in self?.remark(.init(.trouble, "\(notSaved("this conversation", $0)) It will be gone when I quit.")) }
        Talks.onGone = { Timeline.forget(talks: $0) }
        Talks.onDelete = { [weak self] in self?.brain.forget($0) }
        Retention.apply(now: Retention.confirmedDate())
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in Retention.apply(now: Retention.confirmedDate()) }
        Memory.onFailure = { [weak self] in self?.remark(.init(.trouble, $0)) }
        brain.onMemoryChange = { [weak self] in self?.state.notes = Memory.all() }
        noted = state.$notes.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.deadlinesChanged() } }
        _ = Settings.store // loading it posts the notification below, which would read it again and deadlock
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.state.objectWillChange.send() // the orb's colour is a setting
            self?.updateStandby()
            self?.applySilent()
            Appearance.apply()
            self?.keepReady()
            self?.checkAI(onlyIfChanged: true)
            if let self, self.reminds != Settings.remindsDeadlines { self.deadlinesChanged() }
            self?.choicesChanged()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.choicesChanged() } // macOS may let it read the calendar now
        applySilent()

        // `open Eris.app --args --ask "..." [--typed]` tests everything except the microphone.
        let arguments = CommandLine.arguments
        if let i = arguments.firstIndex(of: "--ask"), i + 1 < arguments.count {
            startListening()
            ask(arguments[i + 1], typed: arguments.contains("--typed"))
        } else {
            if Settings.onboarded { startListening() } else { speaker.warm() } // it says hello after the questions
            keepReady()
            // Started by macOS at login, it waits quietly in the menu bar.
            let isLogin = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
            if !isLogin || !Settings.onboarded { openCentre() }
        }
        Log.file = Log.place
        Diagnostics.opened()
    }

    /// In Performance mode the voice is always loaded.
    private func keepReady() {
        if mode != Settings.mode { (mode, _) = (Settings.mode, brain.modeChanged()) }
        if Settings.mode == .performance, Settings.onboarded, !isSilent { speaker.warm() }
    }
    private var mode = Settings.mode

    /// Finds out whether the AI can answer before the user needs it.
    private func checkAI(onlyIfChanged: Bool = false) {
        let provider = Settings.provider, now = provider.company + Settings.model(for: provider) + (provider == .custom ? Settings.serviceAddress + "\(Service.changes)" : "")
        if onlyIfChanged, now == checkedAI { return }
        checkedAI = now
        showHealth()
        // The name of a model may still be being typed.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard self?.checkedAI == now, Settings.onboarded else { return }
            Health.check(provider)
            if provider != .local, Provider.isInstalled("ollama") { Health.check(.local) } // for what is private
            if provider != .custom, Service.isHere { Health.check(.custom) }
        }
    }
    private var checkedAI = ""
    private func showHealth() { state.problem = Health.notice(Settings.provider) }

    private func startListening(asks: Bool = true) {
        HoldKey.start(onArm: { [weak self] in self?.armed() }, onRelease: { [weak self] in self?.released() })
        if asks { Listener.requestPermissions { [weak self] in self?.updateStandby() } } else { updateStandby() }
    }

    /// The first-launch questions have been answered.
    private func begin() {
        Settings.store.set(true, forKey: "onboarded")
        Settings.store.set(true, forKey: "tourOpen")
        centre.title = Settings.assistantName
        startListening(asks: false) // the page before did
        Updates.look()
        // Telling the time needs no AI, so this tries only the key, the microphone, the recognition and the voice.
        let trial = !Listener.mayListen ? "I can't hear you yet, so type to me below." : Settings.wakeWord ? "Try me: say, \(Settings.assistantName), what time is it?"
            : "Try me: hold the Option key for two seconds, then ask me what time it is."
        let hello = "Hi\(Settings.userName.isEmpty ? "" : ", \(Settings.userName)"). I'm \(Settings.assistantName). \(trial)"
        show(.speaking, hello)
        speaker.say(hello)
    }

    func applicationWillTerminate(_ notification: Notification) {
        worker.isQuitting = true // what is ended now goes on after the restart
        Deadlines.untell()
        brain.cancelAll()
        Connections.close()
        Hands.finishEnding()
        Talks.finishWriting()
        Activity.finishWriting()
        Lookup.cleanUp()
        Log.add("closed")
        Log.finishWriting()
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openCentre()
        return false
    }

    @objc private func openCentre() {
        brain.wakeApprovals()
        Health.recheck()
        Notices.clear()
        NSApp.setActivationPolicy(.regular) // in the Dock and app switcher only while the window is open
        centre.makeKeyAndOrderFront(nil)
        centre.orderFrontRegardless() // asked for by voice, macOS may not let it come forward by itself
        NSApp.activate()
        if state.phase == .idle { _ = askForConsent() }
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

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.items.first { $0.action == #selector(toggleSilent) }?.state = isSilent ? .on : .off
        menu.items.first { $0.action == #selector(togglePrivate) }?.state = PrivateSession.isOn ? .on : .off
    }

    // MARK: Private session

    @objc private func togglePrivate() { setPrivate(!PrivateSession.isOn) }

    /// Both ways begin a new conversation, so nothing gets from one side to the other.
    private func setPrivate(_ isWanted: Bool) {
        guard isWanted != PrivateSession.isOn else { return }
        if isWanted { brain.moveToBackground() } else { brain.endPrivate() } // what was asked before may finish
        if !isWanted {
            timers.endPrivate()
            rings = [] // they can name one
        }
        brain.declineNotes()
        if state.phase == .asking { state.phase = .idle } // a question of the other side goes on waiting
        stop()
        clearLog()
        brain.disconnect()
        PrivateSession.isOn = isWanted
        state.isPrivate = isWanted
        if isWanted { Connections.close() }
        if !isWanted {
            Activity.endPrivate()
            Diagnostics.forget()
            FileIndex.shared.go() // it waited
        }
        triggers.refresh()
        show(.idle, isWanted ? "This is a private session. I'll keep nothing of it." : "The private session is over, and nothing of it was kept.")
        settle(after: 3)
    }

    /// "Start a private session", handled here because the AI can't.
    private func privately(_ text: String) -> Bool {
        guard let isWanted = PrivateSession.wanted(by: text) else { return false }
        if isWanted == PrivateSession.isOn {
            fallSilent()
            show(brain.foreground == nil ? .idle : .thinking, isWanted ? "This already is a private session." : "This isn't a private session.")
            if brain.foreground == nil { settle(after: 3) }
        } else { setPrivate(isWanted) }
        return true
    }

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
            updateStandby()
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
        if state.phase == .asking, let asked { // a press meant for something else, just as the question appeared, doesn't count
            if let shownAt = asked.shownAt, Date().timeIntervalSince(shownAt) > 1 { asked.isLong ? openCentre() : confirm(asked) }
            return
        }
        let charge = DispatchWorkItem { [weak self] in
            guard let self else { return }
            MicrophoneTest.shared.stop()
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
        if state.isConfirming { // let go too early
            state.isConfirming = false
            return
        }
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

    /// The key allows what is being asked. It has to be held as long as for talking, so a slip doesn't count.
    private func confirm(_ approval: Approval) {
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state.isConfirming, self.asked === approval else { return }
            self.state.isConfirming = false
            self.brain.reply(true, to: approval)
        }
        state.isConfirming = true
        chargeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(1, Settings.hold), execute: work)
    }

    /// The buttons. A double click must not also allow the next question, unseen.
    private func answer(_ isAllowed: Bool, for span: Span?) {
        guard let asked else { return }
        if isAllowed { guard Grants.isByHand, let shownAt = asked.shownAt, Date().timeIntervalSince(shownAt) > 1 else { return } }
        brain.reply(isAllowed, to: asked, for: span)
    }

    /// Shows the oldest action that needs consent. Returns false if there is none, or the user is busy talking.
    @discardableResult
    func askForConsent() -> Bool { // shows both ends of a long command, so that nothing hides at the end
        guard !isListening, !isTeaching, let approval = brain.asking else { return false }
        if approval.isAboutNote, !rings.isEmpty || !announcements.isEmpty { return false } // the answer comes first
        if asked !== approval || state.phase != .asking { approval.shownAt = Date() }
        asked = approval
        let refuse = Settings.wakeWord ? "say “\(Settings.assistantName), no”" : isSilent ? "click the cross to refuse" : "click the orb to refuse"
        // Without its name, or it could not tell the user's "no" from its own voice.
        let spoken = Settings.wakeWord ? "say my name and no" : refuse
        let detail = approval.detail.split(whereSeparator: \.isNewline).joined(separator: " ")
        show(.asking, approval.isLong ? "OK to \(approval.concern)?\nIt is too long to show here.\nHold ⌥ to read it, or \(refuse)."
             : "OK to \(approval.concern)?\n\(detail.count > 180 ? detail.prefix(110) + " … (\(detail.count - 175) more) … " + detail.suffix(65) : detail)\nHold ⌥ to allow, or \(refuse).")
        if !approval.wasAnnounced {
            approval.wasAnnounced = true
            Notices.waits { [weak self, weak approval] in self?.brain.approvals.contains { $0 === approval } == true }
            speaker.stop()
            if !isSilent, !approval.job.isByItself || !Moments.look().isBlocked { speaker.say("I need your okay to \(approval.concern). Hold the Option key to \(approval.isLong ? "read" : "allow") it, or \(spoken).") }
        }
        return true
    }

    /// The next words are for whoever asked, such as a new note, and not a request.
    private var dictated: ((String) -> Void)?
    private func dictate(_ done: @escaping (String) -> Void) {
        guard !isListening, !isTeaching, !listener.isFinishing else { return }
        listen(handsFree: true)
        if isListening { dictated = done }
    }

    private func listen(handsFree: Bool) {
        MicrophoneTest.shared.stop()
        openedByCharge = false
        dictated = nil
        quietWork?.cancel()
        stopTeaching()
        wasInterrupted = speaker.isSpeaking
        looking += 1
        cutShort()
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
    private func woke(_ text: String, isInterrupting: Bool = false) {
        guard !isListening, !isTeaching else { return }
        chargeWork?.cancel()
        looking += 1
        cutShort() // in silent mode an answer may still be on screen
        warm()
        wasCalled = true
        wasInterrupted = isInterrupting
        isListening = true
        handsFree = true
        show(.listening, text)
        finishWhenQuiet()
    }

    /// Ends what is being said, for good: without this, the reply would come back once it is complete.
    private func cutShort() {
        if speaker.isSpeaking, let job = brain.foreground { (job.isCut, job.cut) = (!job.streamed.isEmpty, job.answer) }
        speaker.stop()
    }

    /// Gets the AI and the voice ready while the user is still talking.
    private func warm() {
        brain.wakeApprovals()
        brain.warm()
        if !isSilent { speaker.warm() }
    }

    /// Waits for a pause after speech, or gives up if nothing is said.
    private func finishWhenQuiet() {
        if state.caption.isEmpty { return finishWhenQuiet(after: Settings.endSilence, wait: Settings.endSilence, patience: 5) }
        let quiet = listener.quiet, ending = Ending(state.caption).wait(Settings.pause)
        let wait = quiet > 3 ? max(ending, 1.3) : ending // a voice too soft to notice: the words are all there is to go by, and they come in bursts
        // Words arrive late, so part of the wait may be over.
        finishWhenQuiet(after: quiet < wait ? max(0.3, wait - quiet) : wait, wait: wait, patience: 5)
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
            let trace = Velocity(lastVoice: self.listener.lastVoiceTick)
            trace.mark(.endpoint)
            Diagnostics.began(after: self.listener.quiet)
            self.listener.finish(within: [.name, .command].contains(Ending(self.state.caption)) ? 0.6 : 1.5) { [weak self] words in
                trace.mark(.transcript)
                trace.route { self?.heard(words) }
            }
        }
        quietWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func heard(_ transcript: String) {
        if let done = dictated {
            dictated = nil
            keepTalking = false
            if !transcript.isEmpty { done(transcript) }
            if brain.approvals.isEmpty, let job = brain.foreground { show(.thinking, job.prompt) } else { settle(after: 0) }
            return
        }
        let text = wasCalled ? WakeWord.corrected(transcript) : transcript
        if !text.isEmpty { used(); if !WakeWord.isAll(of: text) { Tour.did(.talk) } }
        Diagnostics.reached("transcript")
        if WakeWord.isAll(of: text) || text.isEmpty && wasCalled && !wasInterrupted, brain.asking == nil, !isSilent {
            answerCall()
        } else if text.isEmpty {
            state.deepNext = false
            if brain.asking != nil { settle() } else if announcements.isEmpty, rings.isEmpty, let job = brain.foreground { show(.thinking, job.prompt) } else { keepTalking = false; settle(after: 0) }
        } else if WakeWord.isAll(of: text) {
            listen(handsFree: true) // just the name: wait for the request
        } else if silent(text) || privately(text) || halt(text) || refused(text) || takeBack(text) || team(text) || skill(text) || moments(text) || connections(text) || lookBack(text) || files(text) || quick(text) || inFront(text) {
            return
        } else if wasCalled, wasInterrupted, !WakeWord.isIn(text) {
            keepTalking = false
            settle(after: 0) // "Stop it, Tom" silences it, but was meant for someone else
        } else if wasCalled, !WakeWord.isIn(text), WakeWord.words(text).split(separator: " ").count <= 2, brain.asking == nil, !isSilent {
            answerCall() // it woke her, so it was the name, only spelled differently in the end
        } else if touch(text) || look(text) {
            return
        } else if Brain.isOnlyDeepDive(text) {
            state.deepNext = true
            show(.speaking, "Deep dive it is. What should I look into?")
            speaker.say(state.caption)
            keepTalking = !isSilent
        } else {
            ask(text)
        }
    }

    /// Only the name was said, so she says that she is there, and then waits for the request.
    private func answerCall() {
        let answers = Self.answers(to: Settings.userName).filter { $0 != lastAnswer }
        lastAnswer = answers.randomElement() ?? "Yes?"
        show(.speaking, lastAnswer)
        keepTalking = true
        speaker.say(lastAnswer, isKept: true)
    }
    private var lastAnswer = ""
    static func answers(to user: String) -> [String] { user.isEmpty ? ["Yes?", "I'm here.", "I'm listening."] : ["Yes, \(user)?", "I'm here, \(user).", "At your service, \(user)."] }

    private func typed(_ text: String) -> Bool {
        let trace = Velocity()
        trace.mark(.typed)
        return trace.route { routeTyped(text) }
    }

    private func routeTyped(_ text: String) -> Bool {
        wasInterrupted = speaker.isSpeaking
        if Halt(text) != nil { speaker.stop() }
        brain.wakeApprovals()
        used()
        return silent(text) || privately(text) || halt(text) || refused(text) || takeBack(text) || team(text) || skill(text, typed: true) || moments(text) || connections(text, typed: true) || lookBack(text, typed: true) || files(text, typed: true) || quick(text, typed: true) || inFront(text, typed: true) || touch(text, typed: true) || look(text, typed: true) || ask(text, typed: true)
    }

    /// "No" to an action that waits for consent. "Yes" isn't enough, so it only shows the question again.
    private func refused(_ text: String) -> Bool {
        guard let approval = brain.asking else { return false }
        let said = WakeWord.remainder(of: text)
        if ["no", "nope", "no thanks", "no thank you", "don t", "dont", "do not", "no don t", "no dont", "don t do that", "don t do it", "leave it", "not now", "deny"].contains(said) {
            brain.reply(false, to: approval)
        } else if ["yes", "yeah", "yep", "ok", "okay", "sure", "allow", "allow it", "do it", "go ahead", "yes please", "yes do it", "yes go ahead", "of course"].contains(said) {
            approval.wasAnnounced = false
        } else { return false }
        settle(after: 0)
        return true
    }

    /// A simple command that needs no AI. If any part of it doesn't work out before something is done, the AI gets it.
    private func quick(_ text: String, typed: Bool = false) -> Bool {
        guard let commands = Quick.all(in: text) else { return false }
        Velocity.current?.mark(.routed)
        var outcomes: [Quick.Outcome] = []
        for command in commands {
            guard let outcome = command.run(timers) else {
                if outcomes.isEmpty { return false }
                outcomes.append(Quick.Outcome(caption: "I could only do part of that.", isSpoken: true))
                break
            }
            outcomes.append(outcome)
        }
        fallSilent()
        if commands.contains(where: { if case .timer = $0 { true } else { false } }) { Tour.did(.timer) }
        let isSpoken = outcomes.contains(where: \.isSpoken), said = outcomes.filter { !isSpoken || $0.isSpoken }.map(\.caption).last ?? "Done"
        Velocity.current?.mark(.localDone)
        Diagnostics.reached("done", isEnd: !isSpoken)
        state.log += [Entry(fromUser: true, text: text), Entry(fromUser: false, text: isSpoken ? said : said + ".")]
        Activity.add(text, isSpoken ? "Answered without the AI" : "Did it without the AI", said, group: UUID())
        if commands.count > 1 { offerSkill(after: text) }
        brain.tell("Meanwhile the app itself handled “\(text)”: \(outcomes.last?.told ?? said)")
        // The microphone would take a song for a request.
        let hasSound = commands.contains { [.play, .next, .previous].contains($0) || $0 != .pause && Quick.isPlaying }
        keepTalking = !typed && Settings.keepListening && !isSilent && !hasSound
        if isSpoken {
            show(.speaking, said)
            speaker.say(said)
        } else {
            show(.idle, said)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.state.phase == .idle, self.state.caption == said else { return }
                if let job = self.brain.foreground, self.brain.asking == nil { self.show(.thinking, job.prompt) } else { self.settle(after: 0) }
            }
        }
        return true
    }

    /// "Press Send in this window". If it names one thing there, no AI is needed; otherwise the AI gets the window and asks for each step.
    private func touch(_ text: String, typed: Bool = false) -> Bool {
        let deed = Touch.wish(text)
        guard deed != nil || Touch.isAsked(text) else { return false }
        fallSilent()
        let current = looking
        show(.thinking, text, replacing: typed)
        Elements.read { [weak self] found in
            guard let self, self.looking == current else { return } // stopped, or something else was asked
            switch found {
            case .success(let window):
                guard let deed, let item = Touch.find(deed, in: window.items) else {
                    // Nothing to go by, such as a page that a browser keeps to itself. Then the AI tries it its own way, as for any app.
                    if !window.items.contains(where: { $0.isWeb }), Elements.isBrowser(window.app) || window.items.isEmpty { self.ask(text, typed: typed); return }
                    Activity.add(text, "Read a window", window.app)
                    self.ask(text, typed: typed, picture: Look.Picture(data: Data(), app: window.app, text: window.text, window: window, mayTouch: true))
                    return
                }
                self.state.log.append(Entry(fromUser: true, text: text))
                self.brain.touch(deed, item, window, heard: text) { [weak self] outcome in
                    guard let self else { return }
                    let said = Touch.words(outcome)
                    self.state.log.append(Entry(fromUser: false, text: said))
                    self.brain.tell("Meanwhile the app itself handled “\(text)”: \(outcome == .done ? "done" : "it didn't work, or the user didn't allow it")")
                    if self.isListening || self.speaker.isSpeaking || self.brain.foreground != nil || self.state.phase == .asking { if outcome != .done, outcome != .refused { self.announcements.append(said) }; return }
                    if outcome == .refused { return self.settle(after: 0) }
                    guard outcome == .done else { return self.report(said) }
                    self.keepTalking = !typed && Settings.keepListening && !self.isSilent
                    self.show(.idle, "Done")
                    self.settle(after: 1.2)
                }
            case .failure(Look.Problem.notAllowed): _ = self.refuseToLook(text, Elements.need)
            case .failure(let problem as Refusal): _ = self.refuseToLook(text, problem.words.replacing("I don't look at", with: "I don't touch"))
            case .failure: _ = self.refuseToLook(text, "I can't see an open window for that.")
            }
        }
        return true
    }

    /// "Look at this": sends one picture of the front window along with the request.
    func look(_ text: String, typed: Bool = false, isSure: Bool = false) -> Bool {
        guard isSure || Look.isAsked(text) else { return false }
        fallSilent()
        let current = looking
        show(.thinking, text, replacing: typed)
        Task { @MainActor in
            do {
                if let window = try await Elements.wanted(for: text) {
                    guard looking == current else { return }
                    Activity.add(text, "Read a window", window.app)
                    ask(text, typed: typed, picture: Look.Picture(data: Data(), app: window.app, text: window.text, window: window))
                    return
                }
                var picture = try await Look.take()
                if !brain.provider(for: text).seesPictures || Health.ready.contains(where: { !$0.seesPictures }) { picture.text = await Look.text(in: picture.data) }
                guard looking == current else { return } // stopped, or something else was asked
                Activity.add(text, "Looked at a window", picture.app)
                ask(text, typed: typed, picture: picture)
            } catch { if looking == current { _ = refuseToLook(text, Look.words(for: error)) } }
        }
        return true
    }

    func refuseToLook(_ text: String, _ reason: String) -> Bool {
        state.deepNext = false
        state.log += [Entry(fromUser: true, text: text), Entry(fromUser: false, text: reason)]
        report(reason)
        return true
    }

    private func ring(_ timer: String) {
        guard Moments.verdict(.timer, Moments.Now()) == .say else { return }
        for i in 0..<3 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(i)) { NSSound(named: "Glass")?.play() } }
        let news = "Your \(timer) is up."
        state.log.append(Entry(fromUser: false, text: news))
        if state.phase == .asking, !isSilent, !speaker.isSpeaking { return speaker.say(news) } // the question stays on screen
        rings.append(news)
        // While words are still being recognised or worked on, it waits for a gap.
        if !isListening, !isTeaching, !speaker.isSpeaking, brain.foreground == nil, state.phase != .thinking { settle() }
    }

    /// "Turn on silent mode", handled here because the AI can't.
    private func silent(_ text: String) -> Bool {
        guard let isWanted = Silent.wanted(by: text) else { return false }
        if isWanted == isSilent {
            fallSilent()
            if askForConsent() { return true }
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
        // While it is talking, just "stop" is about the talking. Work in the background goes on, and the user is told.
        let isHush = halt == .everything && wasInterrupted && brain.asking == nil && text.firstMatch(of: #/\b(everything|all|abort|kill)\b/#.ignoresCase()) == nil
        if halt == .everything, !isHush {
            stopEverything()
            return true
        }
        looking += 1
        var job = brain.foreground
        if case .cancel(let words) = halt {
            if !words.isEmpty {
                if Quick.all(in: text) != nil { return false } // the timer or the music, not a task about timers
                let wanted = Set(words.split(separator: " "))
                job = (brain.background + [brain.foreground].compactMap { $0 }).last { wanted.isSubset(of: Set(WakeWord.words($0.prompt).split(separator: " "))) }
                if job == nil { return false } // "cancel my meeting" is for the AI
            } else if job == nil, !wasInterrupted { job = brain.background.last }
        }
        keepTalking = false
        state.deepNext = false
        question = nil
        if let job {
            let wasInBackground = job.isBackground
            brain.cancel(job)
            if wasInBackground {
                report("Okay, I've cancelled this one: \(job.prompt)")
                return true
            }
        }
        if job == nil, state.phase == .asking, let asked { brain.reply(false, to: asked) }
        announcements = [] // "stop" means quiet; they are in the conversation
        if isHush, let task = brain.background.last {
            show(.idle, "Still working on: \(task.prompt)\nSay “stop everything” to end that too.")
            settle(after: 4)
        } else { settle(after: 0) }
        return true
    }

    /// Listens for the name whenever the assistant is not listening or speaking already.
    /// Not during “I'm here”: that sounds at once, and switching echo cancelling on mutes the speakers for a moment, in the middle of it.
    private func updateStandby() {
        guard Settings.wakeWord, Settings.onboarded, !isListening, !isTeaching, !MicrophoneTest.shared.isOn else { return listener.leaveStandby() }
        if isSilent || !speaker.isSpeaking { listener.standBy() } else if Settings.interrupt, !speaker.isAnswering { listener.standByToInterrupt() } else { listener.leaveStandby() }
    }

    /// Learns how the recogniser spells the name in this user's voice.
    private func teachName() {
        guard !isListening, !isTeaching, !speaker.isSpeaking else { return }
        MicrophoneTest.shared.stop()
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

    /// "Undo all of that": what the last request changed. More than one change, or not the last thing done, is shown first.
    private func takeBack(_ text: String) -> Bool {
        guard Whole.isMeant(by: text) else { return false }
        guard let whole = Whole.latest() else { return answer(text, Whole.nothing()) }
        if ([brain.foreground].compactMap { $0 } + brain.background).contains(where: { $0.group == whole.group }) { return answer(text, "I'm still at work on that. Say “stop everything” first, then I can take it back.") }
        let done = { [weak self] in self?.brain.tell("The user took back what an earlier request had changed: the app put the files and notes back, so look again before you rely on them") }
        guard whole.needsOK() else {
            done()
            return answer(text, whole.takeBack())
        }
        fallSilent()
        state.log.append(Entry(fromUser: true, text: text))
        brain.ask(Approval(job: Job(prompt: text, isDeep: false), concern: whole.concern, detail: whole.detail, level: .files, grant: nil, isAboutNote: true) { [weak self] isAllowed, _ in
            guard isAllowed else { return }
            done()
            self?.tell(whole.takeBack())
        })
        askForConsent()
        return true
    }

    // MARK: Skills

    /// What she waits to hear before a skill can go on.
    private enum Question { case input(Forge.Kept, [String: String], Skill.Input), name(Skill), reopen(UUID, Chronos.Item?), workspace(Chronos.Item), note(Note), index }
    private var question: (Question, at: Date)?

    private func beginSkills() {
        Forge.onFailure = { [weak self] in self?.remark(.init(.trouble, $0)) }
        Chronos.onFailure = { [weak self] in self?.remark(.init(.trouble, $0)) }
        Workspaces.tell = { [weak self] in self?.tell($0) }
        Forge.onChange = { [weak self] in
            self?.state.skills = Forge.all()
            self?.triggers.refresh()
        }
        brain.onAsk = { [weak self] in
            guard let self, self.state.phase != .asking, self.state.phase == .idle || self.brain.foreground == nil && !self.speaker.isSpeaking else { return }
            self.askForConsent()
        }
        brain.onDraft = { [weak self] in self?.drafted($0, isOnce: $1, $2, isDoubtful: $3) }
        worker.say = { [weak self] in if $1.isByItself { self?.remark(.init(.schedule, $0)) } else { self?.tell($0) } }
        worker.setSilent = { Settings.store.set($0, forKey: "silentMode") }
        worker.finished = { [weak self] in self?.finished($0, $1) }
        triggers.start = { [weak self] in self?.worker.start($0.skill, values: $1, reason: $2) }
        triggers.isRunning = { [weak self] id in self?.worker.runs.contains { $0.skill.id == id } == true }
        worker.onEnd = { [weak self] in self?.triggers.ended($0.skill.id, wasStopped: $1) }
        triggers.missed = { [weak self] in self?.remark(.init(.schedule, $0)) }
        triggers.due = { [weak self] in self?.remark(.init(.reminder, $0)) }
        triggers.moment = { [weak self] in self?.moment($0) }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.calendarStore != nil, self.readOn != "changed" else { return }
            self.readOn = "changed"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.triggers.plan() } // they come in bunches
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in if self?.state.held.isEmpty == false { self?.triggers.plan() } }
        guard !CommandLine.arguments.contains("--ask") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in // the window and the voice come first
            guard let self else { return }
            self.state.skills = Forge.all()
            self.timers.load().forEach { self.remark(.init(.timer, $0)) }
            self.worker.resume()
            self.triggers.begin()
            if !FileIndex.chosen.isEmpty { FileIndex.shared.begin(FileIndex.chosen) }
            self.isReady = true
        }
    }
    /// A date in the memory, or the setting, may be new.
    private func deadlinesChanged() {
        guard isReady, reminds || Settings.remindsDeadlines else { return }
        reminds = Settings.remindsDeadlines
        triggers.plan()
    }

    private func finished(_ run: Worker.Run, _ problem: String?) {
        if let problem {
            let news = "I stopped “\(run.skill.name)”: \(problem)."
            return run.isByItself ? remark(.init(.schedule, news)) : tell(news)
        }
        if run.isResumed { return remark(.init(.schedule, "I was closed in the middle of “\(run.skill.name)”, and have finished it now.")) }
        guard run.reason == Self.byUser, !run.hasSpoken else { return }
        state.log.append(Entry(fromUser: false, text: "Done: \(run.skill.name)."))
        guard state.phase == .idle || state.phase == .thinking && brain.foreground == nil, !isListening else { return }
        show(.idle, "Done")
        settle(after: 1.2)
    }
    private static let byUser = "You started it"

    /// Something about skills that needs no AI, or needs it in a certain form.
    private func skill(_ text: String, typed: Bool = false) -> Bool {
        if let (waiting, at) = question {
            question = nil
            let words = WakeWord.words(text)
            if ["no", "nothing", "never mind", "nevermind", "cancel", "forget it", "leave it", "no thanks", "no thank you"].contains(words) { return answer(text, "All right, I left it.") }
            // Another request instead of an answer.
            let isYes = Resume.yes.contains(WakeWord.remainder(of: text))
            let isOther = !isYes && (Teach.isTaken(words) || Teach.wish(in: text) != nil || text.contains(#/^(?:what|how|why|who|when|where|which|is|are|can|could|do|does)\b/#.ignoresCase()))
            let isOffer = switch waiting { case .reopen, .workspace, .note, .index: true; default: false } // only a yes answers it
            if -at.timeIntervalSinceNow < 120, !isOther, isYes || !isOffer {
                switch waiting {
                case .name(var skill):
                    let name = Memory.clean(text)
                    (skill.name, skill.id) = (name.capitalizedFirst, Skill.id(for: name))
                    skill.phrases = Teach.problem(with: name) == nil ? [name] : []
                    propose(skill, heard: text)
                case .note(let note):
                    var isKept = false
                    Memory.change(for: "Something private", isPrivate: PrivateSession.isOn) { isKept = Memory.save(note, replacing: false) != nil }
                    brain.onMemoryChange()
                    return answer(text, isKept ? "Kept as a private note." : "I couldn't save it.")
                case .input(let kept, let values, let input): run(kept, values.merging([input.name: text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))]) { $1 }, heard: text, typed: typed)
                case .index: _ = files(Find.folderToOffer, typed: typed)
                case .reopen(let id, let workspace): reopen(id, workspace, typed: typed)
                case .workspace(let item): if !quick("open my \(item.name) setup", typed: typed) { report("I couldn't open “\(item.name)”.") }
                }
                return true
            }
        }
        guard let wish = Teach.wish(in: text) else { return workspace(text) }
        switch wish {
        case .run(let id, let values):
            guard let kept = Forge.all().first(where: { $0.id == id }) else { return false }
            run(kept, values, heard: text, typed: typed)
        case .learn(let skill): propose(skill, heard: text)
        case .remember(let name):
            guard let (heard, did) = Teach.lately() else { return answer(text, "I haven't done anything in the last hour that I could remember.") }
            guard let steps = Teach.steps(heard) else { return ask(text, typed: typed, advice: Teach.instructions(for: wish, did: did)) }
            guard name.isEmpty else { propose(Skill(name: name.capitalizedFirst, phrases: Teach.problem(with: name) == nil ? [name] : [], steps: steps), heard: text); return true }
            question = (.name(Skill(name: "New", steps: steps)), Date())
            _ = answer(text, "What should I call it?")
            keepTalking = !typed && !isSilent
        case .design, .plan:
            let words = " \(WakeWord.words(text)) ", now = Forge.all().map(\.skill).filter { words.contains(" \(WakeWord.words($0.name)) ") }.max { $0.name.count < $1.name.count }
            return ask(text, typed: typed, advice: Teach.instructions(for: wish, now: now))
        case .show:
            guard !Forge.all().isEmpty else { return answer(text, "I haven't learned any skills yet. Teach me one, like: when I say movie time, dim the screen and turn on silent mode.") }
            fallSilent()
            stop()
            openCentre()
            state.showsSkills = true
        case .delete(let id):
            guard let kept = Forge.all().first(where: { $0.id == id }) else { return false }
            fallSilent()
            brain.ask(Approval(job: Job(prompt: text, isDeep: false), concern: "delete the skill “\(kept.skill.name)”", detail: kept.skill.words, level: .files, grant: nil, isAboutNote: true) { [weak self] isAllowed, _ in
                if isAllowed { Forge.delete(id); self?.tell("“\(kept.skill.name)” is gone.") }
            })
            askForConsent()
        case .turn(let id, let isOn):
            guard let kept = Forge.all().first(where: { $0.id == id }) else { return false }
            Forge.set(id, isOn: isOn)
            return answer(text, "“\(kept.skill.name)” is \(isOn ? "on" : "off").")
        case .rehearse(let id):
            guard let kept = Forge.all().first(where: { $0.id == id }) else { return false }
            state.log += [Entry(fromUser: true, text: text), Entry(fromUser: false, text: "This is what “\(kept.skill.name)” would do now:\n" + Worker.rehearsal(kept.skill))]
            fallSilent()
            report("Nothing was done. What it would do now is in the conversation.")
        }
        return true
    }
    /// "What can Notion do?", "disconnect Notion". And "say Nguyen as Win", "shorter next time".
    private func connections(_ text: String, typed: Bool = false) -> Bool {
        if let said = Pronunciation.reply(to: text) { return replied(text, Timeline.Reply(text: said), typed: typed) }
        if let said = Liking.reply(to: text, last: state.log.last { !$0.fromUser }) { return replied(text, Timeline.Reply(text: said), typed: typed) }
        guard let (said, isOutside) = Use.reply(to: text) else { return false }
        return replied(text, Timeline.Reply(text: said, isOutside: isOutside), typed: typed)
    }
    /// "What did I do yesterday?": what the app has kept answers that, without the AI.
    private func lookBack(_ text: String, typed: Bool = false) -> Bool {
        if resume(text, typed: typed) || branch(text, typed: typed) { return true }
        guard let wish = Timeline.wish(in: text) else { return false }
        Tour.did(.day)
        if Versions.kinds.contains(wish.kind) {
            fallSilent()
            let turn = looking, notes = Memory.all(), acts = Activity.all
            DispatchQueue.global().async {
                let reply = Versions.answer(wish, heard: text, notes: notes, acts: acts)
                DispatchQueue.main.async {
                    if turn == self.looking { return _ = self.replied(text, reply, typed: typed) }
                    self.enter(text, reply) // something else came first
                }
            }
            return true
        }
        return replied(text, Timeline.reply(to: wish, heard: text), typed: typed)
    }
    /// "Where were we?"
    private func resume(_ text: String, typed: Bool) -> Bool {
        guard Resume.isMeant(by: text) else { return false }
        let talk = Resume.last(), isHere = talk?.id == Talks.current
        if isHere {
            Talks.touch() // the next request belongs to it, however long the break was
            if Resume.isToContinue(text) { return false }
        }
        let topic = talk.flatMap { Resume.topic($0) }, project = Resume.project(Timeline.events(project: nil, from: Date() - 30 * 86400, to: .distantFuture))
        var said = Resume.text(topic, isHere: isHere, project: project, tasks: openTasks, waiting: brain.approvals.count)
        let workspace = Resume.workspace(for: topic.map { $0.isPrivate ? "" : $0.project }.flatMap { $0.isEmpty ? nil : $0 } ?? project?.project ?? "")
        var offer: Question?
        if brain.approvals.isEmpty { // else a yes would be for those
            if let talk, !isHere {
                offer = .reopen(talk.id, workspace)
                said += " Shall I open that conversation again?"
            } else if let workspace {
                offer = .workspace(workspace)
                said += " Shall I open your \(workspace.name) setup?"
            }
        }
        _ = answer(text, said)
        if let offer { wait(for: offer, typed: typed) }
        return true
    }
    /// "Go back to when we talked about the budget and try another way."
    private func branch(_ text: String, typed: Bool) -> Bool {
        switch Branch.reply(to: text) {
        case nil: return false
        case .say(let words): return answer(text, words)
        case .go(let copy, let first):
            fallSilent()
            open(copy, from: first)
            brain.tell(Branch.note)
            report(Branch.done)
            keepTalking = !typed && !isSilent
            return true
        }
    }
    private var openTasks: [Resume.Topic] {
        state.tasks.compactMap { job in Resume.topic(Talk(entries: [Entry(fromUser: true, text: job.prompt, isSecret: job.inPrivate ? true : nil)])) }
    }
    private func wait(for offer: Question, typed: Bool) {
        question = (offer, Date())
        keepTalking = !typed && !isSilent
    }
    private func reopen(_ id: UUID, _ workspace: Chronos.Item?, typed: Bool) {
        fallSilent()
        guard let talk = Talks.all.first(where: { $0.id == id }) else { return report("That conversation is gone.") }
        open(talk)
        report("Here it is." + (workspace.map { " Shall I open your \($0.name) setup, too?" } ?? ""))
        if let workspace { wait(for: .workspace(workspace), typed: typed) }
    }
    private func enter(_ text: String, _ reply: Timeline.Reply) {
        let both = [Entry(fromUser: true, text: text, isSecret: reply.isPrivate ? true : nil), Entry(fromUser: false, text: reply.text, isSecret: reply.isPrivate ? true : nil, isOutside: reply.isOutside ? true : nil)]
        if reply.isPrivate { both.forEach(Talks.leaveOut) } // it isn't to be kept as plain text
        state.log += both
    }
    func replied(_ text: String, _ reply: Timeline.Reply, typed: Bool) -> Bool {
        fallSilent()
        if let mark = reply.go, let talk = Timeline.talk(of: mark) {
            open(talk)
            openCentre()
            Settings.store.set(true, forKey: "showChat")
            state.goal = Timeline.place(of: mark).flatMap { UUID(uuidString: $0.entry) }
            return true
        }
        enter(text, reply)
        report(reply.text)
        if !reply.isPrivate, !reply.isOutside { brain.tell("Meanwhile the app itself handled “\(text)”: \(reply.text)") }
        if let note = reply.offer {
            question = (.note(note), Date())
            keepTalking = !typed && !isSilent
        }
        if let look = reply.look {
            openCentre()
            state.timeline = look
        }
        return true
    }
    /// "Save this as my podcast setup". To open one is an everyday command.
    private func workspace(_ text: String) -> Bool { carryOut(Workspaces.reply(to: text), text) }
    private func carryOut(_ reply: Workspaces.Reply?, _ text: String) -> Bool {
        switch reply {
        case nil: return false
        case .say(let words): return answer(text, words)
        case .show:
            fallSilent()
            stop()
            openCentre()
            state.showsSkills = true
        case .ask(let concern, let detail, let then):
            fallSilent()
            state.log.append(Entry(fromUser: true, text: text))
            brain.ask(Approval(job: Job(prompt: text, isDeep: false), concern: concern, detail: detail, level: .files, grant: nil, isAboutNote: true) { [weak self] isAllowed, _ in
                if let news = then(isAllowed) { self?.tell(news) }
            })
            askForConsent()
        }
        return true
    }
    private var listed: UUID? // the entry that the list of files belongs to: "the second one" means it only as long as nothing else was said
    private var hasOfferedIndex = false, toRead = "" // what was asked about one of them, if it isn't to be opened
    /// "Index my Documents folder", "find the contract with the landlord".
    private func files(_ text: String, typed: Bool = false) -> Bool {
        if !state.hits.isEmpty, state.log.last?.id == listed, let (at, isToRead) = Find.picked(by: text, of: state.hits.count) {
            let hits = state.hits
            if isToRead || !toRead.isEmpty {
                let request = isToRead ? text : toRead
                work(text, typed: typed) { Find.read(hits[at].path, heard: request) }
                return true
            }
            fallSilent()
            state.log.append(Entry(fromUser: true, text: text))
            state.hits = hits
            open(hits[at], inFolder: false, heard: text)
            return true
        }
        guard let wish = Find.wish(in: text) else { return false }
        if let reply = Find.reply(to: wish) { return carryOut(reply, text) }
        if FileIndex.chosen.isEmpty, wish.kind == .read || wish.kind == .find && (!wish.isSure || hasOfferedIndex) { return false }
        let mayOffer = !hasOfferedIndex, notes = Memory.all()
        work(text, typed: typed) { Find.outcome(wish, heard: text, notes: notes, mayOffer: mayOffer) }
        return true
    }
    /// Files can be slow, so nothing waits for them.
    private func work(_ text: String, typed: Bool, _ find: @escaping () -> Find.Outcome) {
        let request = toRead
        fallSilent()
        show(.thinking, text, replacing: typed)
        let turn = looking
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = find()
            DispatchQueue.main.async { if turn == self.looking { self.finish(outcome, text, request, typed: typed) } } // else something else came first
        }
    }
    private func finish(_ outcome: Find.Outcome, _ text: String, _ request: String, typed: Bool) {
        toRead = ""
        switch outcome {
        case .ai: _ = quick(text, typed: typed) || inFront(text, typed: typed) || touch(text, typed: typed) || look(text, typed: typed) || ask(text, typed: typed)
        case .read(let data, let path):
            Activity.add(text, "Read a file", path)
            // "The second one" alone doesn't say what was wanted.
            ask(text, typed: typed, mayStay: false, read: request.isEmpty ? data : "The user was asked which file they mean by “\(request)”. Answer that. \(data)")
        case .compared(let whole, let short):
            fallSilent()
            enter(text, Timeline.Reply(text: whole, isPrivate: true, isOutside: true)) // what the files say isn't kept
            openCentre()
            Settings.store.set(true, forKey: "showChat")
            report(short)
        case .answer(let answer):
            _ = replied(text, Timeline.Reply(text: answer.text, isPrivate: answer.hits.contains { Tidy.isSensitive($0.name) }, isOutside: !answer.hits.isEmpty), typed: typed)
            if answer.offersIndex {
                hasOfferedIndex = true
                wait(for: .index, typed: typed)
            }
            guard !answer.hits.isEmpty else { return }
            (state.hits, listed, toRead) = (answer.hits, state.log.last?.id, answer.isToRead ? text : "")
            keepTalking = !typed && !isSilent
            if answer.hits.count > 1 { openCentre() }
        }
    }
    /// Asks first if it could run something.
    private func open(_ hit: FileIndex.Hit, inFolder: Bool, heard: String) {
        func go() {
            let url = URL(fileURLWithPath: hit.path), isThere = FileManager.default.fileExists(atPath: hit.path)
            if isThere, inFolder { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            let isDone = isThere && (inFolder || NSWorkspace.shared.open(url))
            Activity.add(heard, inFolder ? "Showed a file in its folder" : "Opened a file", hit.path, isHeld: !isDone)
            let said = isDone ? inFolder ? "Here it is." : "I opened “\(hit.name)”." : isThere ? "Nothing on this Mac opens “\(hit.name)”." : "“\(hit.name)” is gone."
            state.log.append(Entry(fromUser: false, text: said, isOutside: true))
            listed = state.log.last?.id
            show(.idle, said)
            settle(after: 2)
        }
        guard !inFolder, let concern = Find.concern(opening: hit.path) else { return go() }
        brain.ask(Approval(job: Job(prompt: heard, isDeep: false), concern: concern, detail: hit.path, level: .files, grant: nil, isAboutNote: true) { isAllowed, _ in if isAllowed { go() } })
        askForConsent()
    }
    func answer(_ text: String, _ reply: String) -> Bool {
        fallSilent()
        state.log += [Entry(fromUser: true, text: text), Entry(fromUser: false, text: reply)]
        report(reply)
        return true
    }

    private func run(_ kept: Forge.Kept, _ values: [String: String], heard: String, typed: Bool) {
        fallSilent()
        guard kept.isReady else { return report(kept.isApproved ? "“\(kept.skill.name)” is switched off." : "“\(kept.skill.name)” isn't approved yet. Look at its steps under Skills in the command centre first.") }
        if let input = kept.skill.inputs.first(where: { values[$0.name] == nil && $0.value == nil }) {
            question = (.input(kept, values, input), Date())
            report(input.question.isEmpty ? "Which \(input.name)?" : input.question)
            keepTalking = !typed && !isSilent
            return
        }
        state.log.append(Entry(fromUser: true, text: heard))
        show(.thinking, kept.skill.name)
        if let problem = worker.start(kept.skill, values: values, reason: Self.byUser) { return report(problem) }
        if values.isEmpty { offerRoutine(kept.skill) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in // a long one goes on in the background
            guard let self, self.state.phase == .thinking, self.brain.foreground == nil, !self.isListening, !self.speaker.isSpeaking else { return }
            self.settle(after: 0)
        }
    }

    /// Shows a new skill with all of its steps. It is saved if the user allows it, and not before.
    private func propose(_ skill: Skill, heard: String, isDoubtful: Bool = false, for job: Job? = nil) {
        if job == nil { fallSilent(); state.log.append(Entry(fromUser: true, text: heard)) }
        if PrivateSession.isOn { return report("This is a private session, so I can't keep a skill.") }
        if let problem = skill.problem ?? Teach.clash(skill) {
            brain.tell("The app didn't take the skill: \(problem)")
            return tell("I can't save that skill yet: \(problem)")
        }
        let old = Forge.all().first { $0.id == skill.id }
        let detail = (old.map { $0.skill.name == skill.name ? "This changes a skill you have.\n" : "This replaces your skill “\($0.skill.name)”.\n" } ?? "") + (isDoubtful ? "It was made after reading pages, files or messages, so look at it closely.\n" : "") + skill.words
        brain.ask(Approval(job: job ?? Job(prompt: heard, isDeep: false), concern: old.map { $0.skill.name == skill.name ? "change the skill “\(skill.name)”" : "replace the skill “\($0.skill.name)” with “\(skill.name)”" } ?? "save the skill “\(skill.name)”", detail: detail, level: .files, grant: nil, isAboutNote: true) { [weak self] isAllowed, _ in
            Activity.add(heard, isAllowed ? "Saved a skill" : "Held back: a new skill", skill.name, isHeld: !isAllowed, level: .files)
            guard isAllowed, Forge.save(skill, origin: job == nil ? "you" : "ai", isApproved: true) else { return }
            self?.brain.tell("The user approved the skill “\(skill.name)”, and the app saved it")
            self?.tell("Learned. \(skill.phrases.first.map { "Say “\($0)” to start it." } ?? skill.starts.first.map { "It starts \($0)." } ?? "Say “run \(skill.name)” to start it.")")
        })
        if job == nil { askForConsent() }
    }

    /// The AI wrote a skill, or split a task into parts.
    private func drafted(_ json: String, isOnce: Bool, _ job: Job, isDoubtful: Bool) -> String? {
        do {
            let skill = try Skill(Data(json.utf8))
            guard isOnce else {
                propose(skill, heard: job.prompt, isDoubtful: isDoubtful, for: job)
                return nil
            }
            brain.ask(Approval(job: job, concern: "start these \(skill.steps.count) parts", detail: (isDoubtful ? "It was made after reading pages, files or messages, so look at it closely.\n" : "") + skill.words, level: .everyday, grant: nil, isAboutNote: true) { [weak self] isAllowed, _ in
                // Agreed to as a plan: whatever would need an OK still does.
                if isAllowed, let problem = self?.worker.start(skill, reason: job.prompt, isApproved: false) { self?.tell(problem) }
            })
        } catch {
            let problem = (error as? Skill.Problem)?.text ?? "it can't be read."
            guard job.wasCorrected else { return problem }
            brain.tell("The app didn't take the skill you wrote: \(problem) Write it again correctly if the user still wants it")
            tell("I made a mistake in that skill: \(problem) Say “try again” and I'll correct it.")
        }
        return nil
    }

    /// After the same request for the third time.
    private func offerSkill(after text: String) {
        guard Forge.isHabit(text) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.remark(.init(.habit, "By the way, that's the third time you've asked for this. Say “remember how you did that”, and I'll make it a skill.", until: Date() + 3600))
        }
    }

    /// Nothing is noted unless the user wants such suggestions.
    private func offerRoutine(_ skill: Skill) {
        guard skill.schedule == nil, skill.event == nil, Moments.verdict(.routine, .init()) != .no, let schedule = Forge.routine(skill.id), let text = Moments.routine(skill, schedule) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.remark(.init(.routine, text, until: Date() + 3600)) }
    }

    // MARK: Answering

    /// Stops speaking and listening, because something was typed.
    func fallSilent() {
        looking += 1
        (dictated, state.timeline, state.hits) = (nil, nil, [])
        cutShort()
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
    func ask(_ text: String, typed: Bool = false, picture: Look.Picture? = nil, mayStay: Bool = true, advice: String? = nil, read: String? = nil) -> Bool {
        if Velocity.current == nil { // direct --ask or a deferred handoff
            let trace = Velocity()
            return trace.route { ask(text, typed: typed, picture: picture, mayStay: mayStay, advice: advice, read: read) }
        }
        Velocity.current?.mark(.routed)
        fallSilent()
        found = nil
        if mayStay, picture == nil, read == nil, answerHere(text, typed: typed) { return true }
        if brain.isFull { // one that was talked over is over
            return refuse(text, typed, Settings.mode.refusal)
        }
        if brain.provider(for: text, with: read).needsInternet, brain.isOffline(), !brain.canStayHere() {
            return refuse(text, typed, "I can't reach the internet right now.")
        }
        if !isSilent { speaker.warm() }
        beginAnewIfOld()
        let log = state.log
        state.log.append(Entry(fromUser: true, text: text, ai: brain.provider(for: text, with: read).company))
        let deep = state.deepNext || Brain.asksForDeepDive(text)
        state.deepNext = false
        state.isDeep = deep
        show(.thinking, text, replacing: typed) // spoken words are already on screen
        let job = brain.ask(text, recent: { Handover.text(log, to: $0) }, isPrivate: state.log.contains { $0.isPrivate == true }, deep: deep, picture: picture, advice: advice, read: read, data: advice == nil && picture == nil && read == nil ? Summary.wanted(in: text).map { Summary.data(for: $0) } : nil) { [weak self] in self?.handle($0, $1, typed: typed) }
        (job.screen, job.talk, job.isAboutOutside) = (Talks.screen, Settings.keepsTalks ? Talks.current : nil, read != nil)
        stepAside(from: job, after: 15)
        if advice == nil, picture == nil, read == nil { offerSkill(after: text) }
        return true
    }

    /// A question about a private note, answered without an AI on the internet. If the note doesn't say, the request goes the usual way.
    private func answerHere(_ text: String, typed: Bool) -> Bool {
        guard Settings.keepsPrivate, Settings.remembers, !PrivateSession.isOn, !state.deepNext, !Brain.asksForDeepDive(text), !brain.provider(for: text).staysHere,
              case let notes = OnDevice.notes(for: text), !notes.isEmpty else { return false }
        let current = looking
        show(.thinking, text, replacing: typed)
        let trace = Velocity.current
        trace?.pending = true
        OnDevice.answer(text, from: notes) { [weak self] answer in
            let previous = Velocity.current
            Velocity.current = trace
            trace?.pending = false
            defer {
                Velocity.current = previous
                trace?.finishIfIdle()
            }
            guard let self, self.looking == current else { return } // stopped, or something else was asked
            guard let answer else { self.ask(text, typed: typed, mayStay: false); return }
            self.beginAnewIfOld()
            self.state.log += [Entry(fromUser: true, text: text, isSecret: true), Entry(fromUser: false, text: answer, isSecret: true)]
            Activity.add("Something private", "Answered from a private note, on this Mac", "A private note", level: .files)
            self.brain.tell("The user asked something about a private note, and the app answered it on this Mac")
            self.report(answer)
            self.keepTalking = !typed && Settings.keepListening && !self.isSilent
        }
        return true
    }

    private func refuse(_ text: String, _ typed: Bool, _ reason: String) -> Bool {
        if !typed { state.log += [Entry(fromUser: true, text: text), Entry(fromUser: false, text: reason)] } // typed words stay in the text box
        report(reason)
        return false
    }

    /// Another conversation may be on screen by the time an answer arrives.
    func log(_ text: String, for job: Job) {
        let entry = Entry(fromUser: false, text: text, isPrivate: job.hasReadPrivate ? true : nil, isSecret: job.hasReadSecret ? true : nil, isOutside: job.isAboutOutside || job.sawWindow ? true : nil, ai: job.company)
        if job.screen == Talks.screen || job.talk == Talks.current {
            if job.talk != Talks.current { Talks.leaveOut(entry) } // its question was deleted, or never saved
            state.log.append(entry)
        } else if let talk = job.talk { Talks.add(entry, to: talk) }
    }

    private func handle(_ job: Job, _ event: BrainEvent, typed: Bool) {
        let previous = Velocity.current
        Velocity.current = job.trace
        defer {
            Velocity.current = previous
            if case .done = event {
                job.trace?.pending = false
                job.trace?.finishIfIdle()
            }
        }
        if case .done = event { job.trace?.mark(.providerDone) }
        if event == .done(error: nil) { Tour.did(.ask) }
        switch event {
        case .session, .trouble, .size: break
        case .delta(let words):
            Diagnostics.reached("AI")
            job.streamed += words
            if !job.isBackground, !isListening, !listener.isFinishing, !job.isCut { speak(job, typed: typed) }
        case .text(let reply):
            defer { (job.streamed, job.spoken) = ("", 0) }
            if job.isCut {
                (job.isCut, job.cut) = (false, reply)
                if reply.contains(where: \.isLetter) { log(reply, for: job) }
                return
            }
            if job.isBackground { return } // only its final answer matters
            if job.streamed.isEmpty { job.streamed = reply }
            guard reply.contains(where: { !$0.isWhitespace }) else { return } // it only saved a note
            log(reply, for: job)
            if !isListening, !listener.isFinishing { return speak(job, typed: typed, isComplete: true) }
            let unsaid = String(Memory.visible(job.streamed, isComplete: true).dropFirst(job.spoken))
            if unsaid.contains(where: \.isLetter) { announcements.append(unsaid) }
        case .tool(let detail):
            // Only long work shows its steps.
            if !job.isBackground, !isListening, !speaker.isSpeaking, brain.asking == nil, Date().timeIntervalSince(job.started) > 8 { show(.thinking, detail) }
        case .ready, .step, .finished, .used, .plan: break
        case .ask: if state.phase != .asking, job === brain.foreground || state.phase == .idle { askForConsent() }
        case .done(let error):
            showHealth()
            if job.isBackground, error == nil, !job.answer.isEmpty, job.answer == job.cut { return } // it was said, up to where the user talked over it
            if job.isBackground, job.isQuiet, job.answer.isEmpty, error == nil {
                log("Done: \(job.prompt)", for: job)
            } else if job.isBackground {
                let answer = error ?? (job.answer.isEmpty ? "I've finished: \(job.prompt)" : job.answer)
                log(answer, for: job)
                announcements.append(answer)
                if !isListening, !isTeaching, !speaker.isSpeaking, brain.foreground == nil {
                    settle()
                    keepTalking = job.isResumed && !typed && Settings.keepListening && !isSilent // it may have asked something
                }
            } else if let error {
                log(error, for: job)
                if isListening { announcements.append(error) } else { report(error) }
            } else if !isListening, !speaker.isSpeaking, brain.approvals.contains(where: { $0.isAboutNote && $0.job === job }) {
                // Without the voice, the answer needs a moment to be read before the question takes its place.
                DispatchQueue.main.asyncAfter(deadline: .now() + (job.answer.isEmpty ? 0 : min(12, 2 + Double(job.answer.count) / 18))) { [weak self] in
                    guard let self, self.brain.foreground == nil, !self.isListening, !self.speaker.isSpeaking, self.state.phase != .asking else { return }
                    self.settle(after: 0)
                }
            } else if job.isQuiet, job.answer.isEmpty { // a simple command: doing it was the answer
                Diagnostics.reached("done", isEnd: true)
                log("Done.", for: job)
                guard !isListening else { return }
                keepTalking = !typed && Settings.keepListening && !isSilent
                show(.idle, "Done")
                settle(after: 1.2)
            } else if job.answer.isEmpty, !isListening, announcements.isEmpty { // one may say that the note could not be saved
                log("Got it.", for: job) // it only saved a note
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
        job.trace?.mark(.sentence)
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
            if self.isListening || self.speaker.isSpeaking || self.state.phase == .asking { return self.stepAside(from: job, after: 2) }
            self.brain.moveToBackground()
            self.keepTalking = false
            self.show(.idle, "I'll carry on in the background.")
            self.settle()
        }
    }

    /// News that nobody asked for. It waits until nothing else is being said.
    func tell(_ news: String, isLogged: Bool = true) {
        aloud[news] = nil
        guard !announcements.contains(news) else { return } // three notes in one reply fail for the same reason
        if isLogged { state.log.append(Entry(fromUser: false, text: news)) }
        announcements.append(news)
        if !isListening, !isTeaching, !speaker.isSpeaking, brain.foreground == nil { settle() }
    }

    // MARK: By itself

    /// What nobody asked for, old and new: `Moments` decides whether it is said now, only shown, kept for later or left out.
    private func remark(_ new: Moments.Remark, isAgain: Bool = false) {
        let now = Moments.look(), verdict = Moments.verdict(new.kind, now)
        if verdict == .no, new.kind == .reminder, !state.held.contains(where: { $0.kind == .reminder }) { Deadlines.undo = nil } // not wanted, so not after a restart either
        guard verdict != .no, !state.held.contains(where: { $0.text == new.text }), !announcements.contains(new.text) else { return }
        var one = new
        if one.entry == nil, verdict != .wait || !now.isPrivate { // what waits for the end of a private session isn't part of it
            let entry = Entry(fromUser: false, text: one.text, isSecret: one.isPrivate ? true : nil, isOutside: one.isPrivate ? true : nil)
            if one.isPrivate { Talks.leaveOut(entry) }
            state.log.append(entry)
            one.entry = entry.id
        }
        if one.entry != nil { Moments.last = (one, state.log.last?.id) }
        if verdict == .wait {
            state.held.append(one)
            if !isAgain { DispatchQueue.main.async { [weak self] in self?.triggers.plan() } } // it knows when to try again
            return
        }
        if one.kind.isIdea { Moments.saidAt = Date() }
        if verdict == .show { Notices.tell(one.kind) }
        let text = now.isInCall ? one.aloud : one.text // others may see the screen
        announcements.append(text)
        aloud[text] = one.kind == .timer ? nil : verdict == .show ? "" : one.aloud // a timer always rings
        if one.kind == .reminder { Deadlines.undo = nil }
        if !isListening, !isTeaching, !speaker.isSpeaking, brain.foreground == nil { settle() }
    }
    /// Tries again with what waits, and says when to look next.
    private func moment(_ now: Date) -> Date? {
        let held = state.held.filter { $0.until > now }
        if !state.held.isEmpty { state.held = [] }
        held.forEach { remark($0, isAgain: true) }
        if !state.held.isEmpty { Moments.whenCallEnds { [weak self] in self?.triggers.plan() } }
        return [Moments.next(now, held: state.held), ahead(now)].compactMap { $0 }.min()
    }
    /// Tells of what starts soon, and says when the next one does. The calendar is read once a day and when macOS says that it changed.
    private func ahead(_ now: Date) -> Date? {
        guard Moments.wantsEvents else {
            (calendarStore, coming, readOn) = (nil, [], "")
            return nil
        }
        if readOn != Usage.day(now) {
            if readOn != "changed" { Activity.add("What is coming up", "Looked in your calendar", "To tell you before an event", level: .personal) }
            readOn = Usage.day(now)
            let store = calendarStore ?? EKEventStore(), start = Calendar.current.startOfDay(for: now)
            calendarStore = store
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let found = Moments.events(start, Calendar.current.date(byAdding: .day, value: 2, to: start)!, in: store)
                DispatchQueue.main.async {
                    guard let self, self.calendarStore === store else { return } // switched off meanwhile
                    self.coming = found
                    self.triggers.plan()
                }
            }
        }
        for one in Moments.starting(coming, now) where told.insert("\(one.from) \(one.title)").inserted { remark(Moments.remark(one)) }
        return [Moments.nextStart(coming, now), Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))].compactMap { $0 }.min()
    }
    private func choicesChanged() {
        guard isReady, choices != Moments.choices else { return }
        choices = Moments.choices
        triggers.plan()
    }
    private func chose(_ choice: HeldChip.Choice, for one: Moments.Remark) {
        state.held.removeAll { choice == .seen ? $0.id == one.id : $0.kind == one.kind }
        if !state.held.contains(where: { $0.kind == .reminder }) { Deadlines.undo = nil }
        if choice == .notNow { Moments.notNow(one.kind) }
        if choice == .stop { Moments.set(one.kind, isOn: false) }
    }
    /// "Set quiet hours from 10 pm to 7 am", and right after a remark "why do you tell me this?", "not now" or "don't tell me that again".
    private func moments(_ text: String) -> Bool {
        if let part = Helping.wish(in: text) {
            Helping.open(part)
            openCentre()
            return answer(text, Helping.reply(part))
        }
        let last = Moments.last.flatMap { $0.entry == state.log.last?.id ? $0.remark : nil }
        guard let wish = Moments.wish(in: text, isAfter: last != nil) else { return false }
        if let last, ["why", "not now", "stop"].contains(wish[0]) {
            if wish[0] == "why" {
                _ = answer(text, Moments.why(last.kind))
                Moments.last?.entry = state.log.last?.id // "then don't tell me that again"
                return true
            }
            guard last.kind.canStop else { return wish[0] == "stop" && answer(text, Moments.why(last.kind)) }
            chose(wish[0] == "stop" ? .stop : .notNow, for: last)
            return answer(text, wish[0] == "stop" ? "All right, I won't. You can switch it on again in the settings." : last.kind == .reminder ? "All right, no more reminders today." : "All right, not today.")
        }
        return wish == ["brief"] ? brief(text) : Moments.reply(to: wish).map { answer(text, $0) } ?? false
    }

    /// The first use of a day, once what the user said has been dealt with.
    private func used() {
        DispatchQueue.main.async { [weak self] in
            if Moments.wantsBriefing() { _ = self?.brief(nil) }
        }
    }
    /// "Brief me", or by itself without a text.
    private func brief(_ text: String?) -> Bool {
        let now = Date(), today = Calendar.current.startOfDay(for: now)
        Settings.store.set(Moments.day(now), forKey: "briefedOn")
        if let text {
            fallSilent()
            show(.thinking, text)
        }
        let current = looking, talk = Resume.last(Talks.all.filter { $0.updated < today && $0.updated > today - 7 * 86400 })
        let open = [talk == nil, state.tasks.isEmpty, brain.approvals.isEmpty].contains(false) ? Resume.text(talk.flatMap { Resume.topic($0) }, isHere: false, project: nil, tasks: openTasks, waiting: brain.approvals.count) : ""
        let due = Settings.remembers ? Deadlines.text("soon") : "", planned = Moments.planned(now)
        Moments.gather(now, isAsked: text != nil) { [weak self] events, closed, mail in
            guard let self, text == nil || self.looking == current else { return } // stopped, or something else was asked
            let said = Moments.briefing(now, name: Settings.userName, events: events, closed: closed, due: due.hasPrefix("Due") ? due : "", planned: planned, mail: mail, open: open)
            if events != nil || mail != nil { Activity.add(text ?? "The briefing of the day", events == nil ? "Counted your unread email" : "Looked in your calendar", "", level: .personal) }
            if let text { _ = self.replied(text, .init(text: said.text, isPrivate: true, isOutside: true), typed: true) }
            else { self.remark(.init(.briefing, said.text, aloud: said.aloud, until: now + 7200, isPrivate: true)) }
        }
        return true
    }

    private func report(_ problem: String) {
        keepTalking = false
        show(.speaking, problem)
        speaker.say(problem)
    }

    /// Nothing left to say: give any waiting news, listen for a reply, or leave.
    func settle(after delay: Double = 4) {
        if askForConsent() { return }
        if !rings.isEmpty || !announcements.isEmpty {
            let news = rings.isEmpty ? announcements.removeFirst() : rings.removeFirst()
            let own = aloud.removeValue(forKey: news)
            var words = own ?? news, seen = news
            if own?.isEmpty == false { // a remark that waited for its turn, and that may have come in a call
                let now = Moments.look()
                if now.isInCall { seen = words }
                if now.isBlocked { words = "" }
            }
            show(.speaking, seen)
            return speaker.say(words.isEmpty ? news : words, isAloud: !words.isEmpty)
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

    func show(_ phase: Phase, _ caption: String, replacing: Bool = true) {
        hideWork?.cancel()
        state.phase = phase
        if replacing, caption != state.caption { state.captionID += 1 }
        state.caption = caption
        if !centre.isKeyWindow, !state.visible || !popUp.isVisible { popUp.present() }
        state.visible = true
        // About to speak: the microphone opens again, with echo cancelling, once it does.
        if phase == .speaking, !isSilent, !speaker.isSpeaking { listener.leaveStandby() } else { updateStandby() }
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

    /// Also ends work in the background, and says so.
    @objc private func stopEverything() {
        Tour.did(.stop)
        let tasks = brain.background
        isStopping = true
        brain.declineNotes()
        tasks.forEach(brain.cancel)
        Connections.stop()
        stop()
        Hands.endStrays()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { Hands.endStrays() } // those of an AI that needed a moment to end
        guard !tasks.isEmpty else { return }
        show(.idle, tasks.count == 1 ? "Stopped. That includes: \(tasks[0].prompt)" : "Stopped everything, including \(tasks.count) tasks in the background.")
        settle(after: 3)
    }

    /// Stops what is on screen. Background tasks carry on; the menu, "stop" or the command centre end those.
    @objc private func stop() {
        chargeWork?.cancel()
        quietWork?.cancel()
        stopTeaching()
        dictated = nil
        state.deepNext = false
        looking += 1
        brain.stopTouching()
        isListening = false
        keepTalking = false
        announcements = []
        listener.stop()
        isStopping = true
        if state.phase == .asking, let asked { brain.reply(false, to: asked) }
        for job in [brain.foreground, rewriting].compactMap({ $0 }) { brain.cancel(job) }
        speaker.stop()
        hide(atOnce: true)
        isStopping = false
        if !askForConsent(), !rings.isEmpty { settle() } // work in the background may still need an answer
    }

    private func newConversation() {
        question = nil
        brain.declineNotes()
        stop()
        clearLog()
        if state.phase != .asking { state.caption = "" } // work in the background may need an answer
    }

    private func clearLog() {
        brain.newConversation()
        Talks.startNew()
        state.log = []
    }

    /// After hours without a word, the next request starts a new conversation. The old one stays in the list.
    private func beginAnewIfOld() {
        if Talks.isOld, brain.foreground == nil, brain.background.allSatisfy(\.isSkill), brain.asking == nil { clearLog() }
    }

    /// Goes on with a saved conversation. The AI gets its last messages along with the next request.
    /// With `first`, `talk` is a new branch of that one.
    private func open(_ talk: Talk, from first: Talk? = nil) {
        guard talk.id != Talks.current else { return Talks.touch() }
        cutShort()
        brain.moveToBackground() // what it was doing may finish, and an action that waits for consent goes on waiting
        if state.phase == .asking { state.phase = .idle }
        state.caption = ""
        let marks = first?.id == Talks.current ? brain.marks : nil
        clearLog()
        if let first {
            Talks.branch(talk)
            brain.branched(from: first.entries, marks)
        } else {
            Talks.open(talk)
            brain.reopened(talk.entries)
        }
        state.log = talk.entries
        stop()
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

signal(SIGPIPE, SIG_IGN) // a helper that quits early must not take the app with it
setvbuf(stdout, nil, _IOLBF, 0)
if let i = CommandLine.arguments.firstIndex(of: "--reach"), i + 1 < CommandLine.arguments.count { // for the self-check, from inside the box
    exit(reaches(app: pid_t(CommandLine.arguments[i + 1]) ?? 0) ? 1 : 0)
}
if CommandLine.arguments.contains("--velocity-bench") { velocityBenchmark(); exit(0) }
let delegate = AppDelegate()
let app = NSApplication.shared
if let i = CommandLine.arguments.firstIndex(of: "--self-check") {
    selfCheck()
    if i + 1 < CommandLine.arguments.count {
        try phraseCheck(CommandLine.arguments[i + 1] + "/phrases.json")
        try safetyCheck(CommandLine.arguments[i + 1] + "/safety.json")
        try recallCheck(CommandLine.arguments[i + 1] + "/recall.json")
        chronosCheck()
        try takeBackCheck(CommandLine.arguments[i + 1] + "/chronos.json")
        try keptCheck()
        try versionsCheck()
        try timelineCheck(CommandLine.arguments[i + 1] + "/chronos.json")
        try summaryCheck(CommandLine.arguments[i + 1] + "/chronos.json")
        try resumeCheck(CommandLine.arguments[i + 1] + "/chronos.json")
        try placesCheck(CommandLine.arguments[i + 1] + "/chronos.json")
        try workspaceCheck(CommandLine.arguments[i + 1] + "/chronos.json")
        try momentsCheck(CommandLine.arguments[i + 1] + "/presence.json")
        try briefingCheck(CommandLine.arguments[i + 1] + "/presence.json")
        try aheadCheck(CommandLine.arguments[i + 1] + "/presence.json")
        try skillCheck(CommandLine.arguments[i + 1] + "/skills.json")
        try readingCheck(CommandLine.arguments[i + 1] + "/vision.json")
        selectedCheck()
        try inFrontCheck()
        try elementsCheck(CommandLine.arguments[i + 1] + "/vision.json")
        try touchCheck(CommandLine.arguments[i + 1] + "/vision.json")
        try filesCheck(CommandLine.arguments[i + 1] + "/vision.json")
        try connectionsCheck(CommandLine.arguments[i + 1])
        try useCheck(CommandLine.arguments[i + 1] + "/connect.json")
        try extensionsCheck(CommandLine.arguments[i + 1])
        try voiceCheck(CommandLine.arguments[i + 1] + "/presence.json")
        microphoneCheck()
        languageCheck()
        try mannerCheck(CommandLine.arguments[i + 1] + "/presence.json")
        try branchCheck(CommandLine.arguments[i + 1] + "/presence.json")
        try overviewCheck(CommandLine.arguments[i + 1] + "/interface.json")
        try projectsCheck(CommandLine.arguments[i + 1] + "/interface.json")
        appearanceCheck()
        try waveCheck(CommandLine.arguments[i + 1] + "/interface.json")
        try microphoneTestCheck(CommandLine.arguments[i + 1] + "/interface.json")
        try helpingCheck(CommandLine.arguments[i + 1] + "/interface.json")
        try suitedCheck(CommandLine.arguments[i + 1] + "/interface.json")
        try paletteCheck(CommandLine.arguments[i + 1] + "/interface.json")
        try reachCheck(CommandLine.arguments[i + 1] + "/interface.json")
        try likingCheck(CommandLine.arguments[i + 1] + "/evolution.json")
        try backupCheck(CommandLine.arguments[i + 1])
        try teamCheck(CommandLine.arguments[i + 1] + "/evolution.json")
    }
} else if let i = CommandLine.arguments.firstIndex(of: "--check-extension"), i + 1 < CommandLine.arguments.count {
    exit(Extension.check(CommandLine.arguments[i + 1]))
} else if let i = CommandLine.arguments.firstIndex(of: "--hear"), i + 1 < CommandLine.arguments.count {
    // `open -W -o out.txt Eris.app --args --hear speech.wav` shows what the wake word makes of a recording.
    let listener = Listener()
    listener.onWake = { print("woke:", $0) }
    listener.onText = { print("text:", $0) }
    try listener.rehearse(URL(fileURLWithPath: CommandLine.arguments[i + 1])) { exit(0) }
    app.run()
} else if CommandLine.arguments.contains("--echo") {
    soundTest()
    app.run()
} else {
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    app.run()
}

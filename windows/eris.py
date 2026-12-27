"""Eris for Windows. Run with no arguments, or: --self-check, --ask "..." [--typed], --hear speech.wav"""
import re, sys, tempfile, time
from pathlib import Path
import brain as thinking
import memory, settings, wakeword
from brain import Brain
from holdkey import HoldGesture, HoldKey


def complete_sentences(text):
    """How many characters at the start of a growing reply are finished sentences."""
    ends = [m.end() for m in re.finditer(r"[.!?][\"”’)]*\s", text)]
    return ends[-1] if ends else 0


def self_check():
    from provider import arguments, parse
    assert parse("claude", '{"type":"system","subtype":"init","session_id":"a"}') == [("session", "a")]
    assert parse("claude", '{"type":"assistant","message":{"content":[{"type":"text","text":"Hi"},'
                 '{"type":"tool_use","name":"Bash","input":{"description":"Open Edge"}}]}}') == [("text", "Hi"), ("tool", "Open Edge")]
    assert parse("claude", '{"type":"assistant","error":"x","message":{"content":[{"type":"text","text":"Not logged in"}]}}') == []
    assert parse("claude", '{"type":"result","is_error":false,"result":"Hi"}') == [("done", None)]
    assert parse("claude", '{"type":"result","is_error":true,"result":"boom"}') == [("done", "boom")]
    assert parse("claude", '{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}}') == [("delta", "Hi")]
    assert "overloaded" in parse("claude", '{"type":"result","is_error":true,"result":"API Error: 529 {}"}')[0][1]
    assert "opus" in arguments("claude", "", deep=True)
    assert complete_sentences("It's 3.5 miles") == 0 and complete_sentences("Hi. How are") == 4 and complete_sentences("Hi.") == 0
    assert parse("claude", "not json") == parse("claude", "[]") == []
    assert parse("chatgpt", '{"type":"thread.started","thread_id":"b"}') == [("session", "b")]
    assert parse("chatgpt", '{"type":"item.completed","item":{"type":"agent_message","text":"Hi"}}') == [("text", "Hi")]
    assert parse("chatgpt", '{"type":"item.started","item":{"type":"command_execution"}}') == [("tool", "Running a command")]
    assert parse("chatgpt", '{"type":"turn.completed","usage":{}}') == [("done", None)]
    assert parse("chatgpt", '{"type":"error","message":"Reconnecting... 2/5 (stream closed)"}') == []
    assert parse("chatgpt", '{"type":"turn.failed","error":{"message":"boom"}}') == [("done", "boom")]
    assert "sign in to ChatGPT" in parse("chatgpt", '{"type":"error","message":"unexpected status 401 Unauthorized"}')[0][1]

    assert wakeword.is_in("What's the weather like, Eris?", "Eris", [])
    assert wakeword.is_in("Iris, open Notepad", "Eris", [])
    assert not wakeword.is_in("I flew to Paris with Eric", "Eris", [])
    assert not wakeword.is_in("Iris, open Notepad", "Friday", [])
    assert wakeword.is_in("hey my man do it", "Maimun", ["my man"])
    assert wakeword.is_all("Hey, Eris!", "Eris", []) and not wakeword.is_all("Eris stop", "Eris", [])
    assert wakeword.remainder("Eris, stop that.", "Eris", []) == "stop that"
    assert wakeword.is_in("Hello Zoe", "Zoë", []) and wakeword.is_in("Jarvis, hi", "J.A.R.V.I.S.", [])

    halt = lambda words: wakeword.halt(words, "Eris", [])
    assert halt("Eris, please stop") == halt("Never mind.") == halt("That's enough") == ("quiet", "")
    assert halt("cancel that") == ("cancel", "") and halt("cancel the research task") == ("cancel", "research")
    assert halt("What's the next stop?") is None and halt("open Notepad") is None
    for yes in ("Eris, do a deep-dive on batteries", "Deep dive into electric bikes", "Give me a deep dive on that", "compare these, deep dive"):
        assert thinking.asks_for_deep_dive(yes), yes
    for no in ("dive deep into the sea", "Don't do a deep dive, just a quick answer", "What is a deep dive?", "Book a deep dive in the Red Sea"):
        assert not thinking.asks_for_deep_dive(no), no
    assert thinking.is_only_deep_dive("Eris, do a deep dive.") and not thinking.is_only_deep_dive("deep dive on that")

    rex = memory.Note("Rex", ["my dog"], "Border collie. Vet: [[Park Vet]].")
    assert memory.parse(memory.as_text(rex).replace("\n", "\r\n"), "x") == rex and rex.links == ["park vet"]
    assert rex.is_mentioned("How old is my dog?") and not rex.is_mentioned("rexona")
    assert memory.Note("Tax files").is_mentioned("where's my tax file") and memory.Note("C++").is_mentioned("learn c++")
    assert memory.Note("東京").is_mentioned("東京の天気") and not memory.Note("A").is_mentioned("what a day")
    for reply in ('Hi. <remember name="Rex" also="my dog">Collie.</remember>', "Hi. <rem", 'Hi. <remember name="Rex">Bord', 'Hi. <forget name="Rex"/>'):
        assert memory.visible(reply) == "Hi. ", reply
    assert memory.visible('Hi.\n<remember name="X">no end\nBye.', is_complete=True) == "Hi.\n\nBye." and memory.visible("2 < 3") == "2 < 3"

    with tempfile.TemporaryDirectory() as folder:  # a rename to one of its other names must keep the note
        real, memory.folder = memory.folder, lambda: Path(folder)
        memory.save(memory.Note("Rex", ["Rexy", "my dog"], "Collie."))
        assert memory.absorb('<remember name="Rexy">Five.</remember><forget name="Rex"/>')
        assert [(n.name, n.also, n.facts) for n in memory.everything()] == [("Rexy", ["my dog"], "Collie.\nFive.")]
        memory.folder = real

    for reply in ("<quiet/>", "`<quiet/>`.", "<quiet>Done</quiet>"):
        assert memory.visible(reply, is_complete=True) == "", reply
    assert memory.visible("Nine. <quiet", is_complete=True) == "Nine. " and memory.visible("<quiet/>.\n") == "" == memory.visible("<quiet>Done. </quiet>")
    assert memory.visible("<qui") == "" and memory.visible("Hi. <quiet/>") == "Hi. " == memory.visible("Hi. <quiet/>", is_complete=True)

    corrected = lambda text: wakeword.corrected(text, "Eris", [])
    assert corrected("Where is scroll down a bit?") == "Eris, scroll down a bit?" and corrected("Hey Siri, what's the weather?") == "Eris, what's the weather?"
    assert corrected("Paris silent mode") == "Eris, silent mode"
    for other in ("Paris.", "Paris would be nice", "Eric, can you pass the salt?", "Harris, how are you", "Eric will be late", "Where is my phone?", "Here is what I think", "Where is the silent mode", "Eris, open Notes"):
        assert corrected(other) == other, other
    silent = lambda text, phrase="silent mode": wakeword.wants_silence(text, phrase, "Eris", [])
    for yes in ("Eris, silent mode", "Turn on silent mode, please.", "go into silence mode", "I'd like silent mode", "turn silent mode back on",
                "Can you switch to silent mode?", "put yourself in silent mode", "turn on the silent mode right now", "go silent"):
        assert silent(yes) is True, yes
    for no in ("Turn silent mode off", "turn of silent mode", "Eris, exit silent mode", "get out of silent mode", "stop silent mode",
               "switch back from silent mode", "turn off the silent mode, thanks", "I'm done with silent mode"):
        assert silent(no) is False, no
    for other in ("What is silent mode?", "don't turn on silent mode", "put my phone in silent mode", "can I use silent mode",
                  "can you use silent mode", "silent", "open Notes"):
        assert silent(other) is None, other
    assert silent("Eris, go dark", "go dark") and silent("stop go dark", "go dark") is False and silent("silent mode", "go dark")
    assert silent("open notes", "notes") is None and silent("turn off silent mode", "silent") is False and silent("hush", "Eris hush")
    for good in ("Library mode", "go dark", "whisper", "Eris hush", "Café Mode", "don't speak"):
        assert wakeword.is_good_phrase(good), good
    for bad in ("stop", "a", "", "Eris", "open", "read", "turn off", "thank you", "yes", "deep dive", "what", "please", "music", "lights", "scroll down", "quiet again", "hush now"):
        assert not wakeword.is_good_phrase(bad), bad

    hold = HoldGesture()
    assert [hold.update(True, False), hold.update(True, False), hold.update(False, False), hold.update(False, False)] == ["arm", None, "release", None]
    assert [hold.update(True, False), hold.update(True, True)] == ["arm", "release"]
    assert hold.update(True, False) is None  # still held after typing: wait for a fresh press
    print("self-check passed")


def hear(path):
    """Plays a 16 kHz mono recording through standby, to test the wake word without speaking."""
    import queue, wave
    import numpy as np
    from listener import BLOCK, RATE, SECONDS, Listener
    with wave.open(path) as file:
        assert (file.getframerate(), file.getnchannels(), file.getsampwidth()) == (RATE, 1, 2), "needs 16 kHz mono, 16-bit"
        sound = np.frombuffer(file.readframes(file.getnframes()), "<i2").astype("f4") / 32768
    todo = queue.Queue()
    listener = Listener(todo.put)
    listener.on_wake = lambda words: print("woke:", words)
    listener.on_text = lambda words: print("text:", words)
    listener._mode = "standby"
    for start in range(0, len(sound) - BLOCK, BLOCK):
        listener.hear(sound[start:start + BLOCK])
        time.sleep(SECONDS)
        while not todo.empty():
            todo.get()()
    end = time.monotonic() + 8  # let the last sentence through
    while time.monotonic() < end and listener._pending:
        try:
            todo.get(timeout=0.5)()
        except queue.Empty:
            pass


def main():
    from PySide6.QtCore import QObject, QTimer, Qt, Signal
    from PySide6.QtGui import QIcon
    from PySide6.QtNetwork import QLocalServer, QLocalSocket, QNetworkInformation
    from PySide6.QtWidgets import QApplication, QMenu, QSystemTrayIcon
    from listener import Listener
    from orb import PopUp
    from silent import FloatingButton, Pane
    from speaker import Speaker
    from window import MainWindow

    class State(QObject):
        """What the orb and the window show."""
        changed = Signal()
        phase, caption, caption_id, visible, level = "idle", "", 0, False, 0.0  # the orb reads level every frame
        is_deep = False  # working on a deep dive

        def __init__(self):
            super().__init__()
            self.log = []  # (from the user?, text)
            self.tasks = []  # running in the background
            self.notes = []  # the long-term memory

    class Poster(QObject):
        """Runs functions on the main thread, from any thread."""
        call = Signal(object)

        def __init__(self):
            super().__init__()
            self.call.connect(self._run, Qt.ConnectionType.QueuedConnection)

        def _run(self, function):
            function()

    class App:
        def __init__(self):
            self._poster = Poster()
            self.post = self._poster.call.emit
            self.state = State()
            self.brain, self.listener, self.speaker = Brain(self.post), Listener(self.post), Speaker(self.post)
            self.is_listening = self.is_teaching = self.hands_free = self.keep_talking = self.opened_by_charge = False
            self.announcements = []  # answers that arrived while the user was talking or being answered
            self.last_text = 0.0
            self.deep_next = False  # "deep dive" was said on its own, so the request is still to come
            self.was_interrupted = False  # the user started talking over an answer
            self.was_called = False  # by name, not with the key or in the course of a conversation
            self.is_silent = False

            once = lambda action: QTimer(self.state, singleShot=True, timeout=action)
            self.hide_timer, self.close_timer = once(self.hide), once(lambda: self.popup.hide())
            self.charge_timer, self.fire_timer = once(self._charge), once(lambda: self.listen(hands_free=False))
            self.quiet_timer = once(self._maybe_finish)

            self.speaker.on_idle = self._spoken
            self.speaker.on_level = self._level
            self.listener.on_level = lambda level: self.is_listening and self._level(level)
            self.listener.on_text = self._hearing
            self.listener.on_wake = self._woke
            self.brain.on_background_change = self._tasks_changed
            self.brain.on_memory_change = self.refresh_notes

            QNetworkInformation.loadDefaultBackend()
            self.orb_popup, self.pane = PopUp(self.state, self.stop), Pane(self.state, self.stop)
            self.button = FloatingButton(self.state, self._button_clicked, [
                ("Open", self.open_window), ("Leave silent mode", lambda: self.set_silent(False))])
            self.window = MainWindow(self)
            self.key = HoldKey(self._armed, self._released)
            self.key_timer = QTimer(self.state, interval=70, timeout=self.key.poll)
            QTimer(self.state, interval=1000, timeout=self._check).start()

            self.tray = QSystemTrayIcon(qt.windowIcon(), self.state)
            self.menu = QMenu()
            self.menu.addAction("Open", self.open_window)
            self.menu.addAction("Hold Ctrl to talk").setEnabled(False)
            self.menu.addSeparator()
            self.menu.addAction("Stop", self.stop)
            self.silent_action = self.menu.addAction("Silent mode", lambda: self.set_silent(not self.is_silent))
            self.silent_action.setCheckable(True)
            self.menu.addAction("Quit", qt.quit)
            self.tray.setContextMenu(self.menu)
            self.tray.setToolTip(settings.name())
            self.tray.activated.connect(
                lambda reason: reason == QSystemTrayIcon.ActivationReason.Trigger and self.open_window())
            self.tray.show()
            self.apply_silent(is_starting=True)

        # Starting up

        def _check(self):
            settings.flush()
            for part in (self.listener, self.brain, self.speaker):
                part.check()

        def start_listening(self):
            self.key_timer.start()
            self.update_standby()

        def begin(self):
            """The first-launch questions have been answered."""
            settings.put("onboarded", True)
            self.window.rebuild()
            self.apply_silent(is_starting=True)
            self.tray.setToolTip(settings.name())
            self.start_listening()
            user = settings.get("userName")
            hello = f"Hi{', ' + user if user else ''}. I'm {settings.name()}. Good to meet you."
            self.show("speaking", hello)
            self.speaker.say(hello)

        def open_window(self):
            self.popup.hide()  # one orb at a time
            self.window.showNormal()
            self.window.raise_()
            self.window.activateWindow()

        def _level(self, level):
            self.state.level = level

        def _tasks_changed(self):
            self.state.tasks = list(self.brain.background)
            self.state.changed.emit()

        def refresh_notes(self):
            self.state.notes = memory.everything()
            self.state.changed.emit()

        # Silent mode

        @property
        def popup(self):
            return self.pane if self.is_silent else self.orb_popup

        @property
        def is_reading(self):
            """An answer is on screen in silent mode, which nobody is speaking."""
            return self.is_silent and self.speaker.is_speaking and not self.brain.foreground

        def set_silent(self, on):
            settings.put("silentMode", on and settings.get("onboarded"))
            self.apply_silent()

        def apply_silent(self, is_starting=False):
            """The setting can change from the menu, the window or by voice, so they all end up here."""
            on = settings.get("silentMode") and settings.get("onboarded")
            self.silent_action.setChecked(on)
            self.window.silent_changed()
            if on == self.is_silent:
                return
            was_visible = self.state.visible
            self.speaker.stop()
            self.keep_talking = False
            self.popup.hide()
            self.is_silent = on
            self.button.present() if on else self.button.hide()
            if is_starting:
                return
            if self.is_listening or self.is_teaching or self.brain.foreground:  # carry on in the other pop-up
                if was_visible and not self.window.isActiveWindow():
                    self.popup.present()
            else:
                calling = " or say my name" if settings.get("wakeWord") else ""
                self.show("idle", f"Silent mode is on. Click the button{calling} to talk." if on else "Silent mode is off.")
                self.settle(3000)

        def _silence(self, words):
            """"Turn on silent mode", handled here because the AI can't."""
            on = wakeword.wants_silence(words)
            if on is None:
                return False
            if on == self.is_silent:
                self._fall_silent()
                self.show("thinking" if self.brain.foreground else "idle",
                          f"Silent mode is already on. Say “turn off {wakeword.silent_phrase()}” to leave it." if on else "Silent mode is already off.")
                if not self.brain.foreground:
                    self.settle(3000)
            else:
                self.brain.move_to_background()  # whatever it was doing may finish
                self.set_silent(on)
            return True

        def _button_clicked(self):
            if self.state.phase == "idle" or self.is_reading:
                self.listen(hands_free=True)
            else:
                self.stop()

        def _goes_on(self, typed):
            """Whether to listen for a reply after an answer. While reading, the microphone would only be in the way."""
            return not typed and settings.get("keepListening") and not self.is_silent

        # Listening

        def _armed(self):
            """The key is being held. Show the orb powering up, then listen."""
            self.charge_timer.start(400)

        def _charge(self):
            if not self.state.visible:
                self.opened_by_charge = True
                self.show("idle", "")
            if self.is_silent or not self.speaker.is_speaking:
                self.listener.arm()  # after show(), which may close the microphone
            self.fire_timer.start(int(max(0.1, settings.get("hold") - 0.4) * 1000))

        def _released(self):
            self.charge_timer.stop()
            self.fire_timer.stop()
            if self.is_listening:
                self.hands_free = True
                self._finish_when_quiet()
            elif self.opened_by_charge:  # let go too early
                self.opened_by_charge = False
                self.hide()
            else:
                self.update_standby()  # closes a microphone that was opened ahead

        def listen(self, hands_free):
            self.opened_by_charge = False
            self.quiet_timer.stop()
            self.is_teaching = False
            self.was_interrupted = self.speaker.is_speaking
            self.speaker.stop()
            self.was_called = False
            self.is_listening, self.hands_free = True, hands_free
            problem = self.listener.start(is_fresh=self.was_interrupted and not self.is_silent)  # before the orb says that it is listening
            self.show("listening", "")
            self._warm()
            if problem:
                self.is_listening = False
                self.report(problem)
            elif hands_free:
                self._finish_when_quiet()

        def _hearing(self, words):
            if self.is_listening:
                self.state.caption = words
                self.state.changed.emit()
                if self.hands_free:
                    self._finish_when_quiet()

        def _woke(self, words):
            """The name was heard while standing by. The listener keeps going, so the whole sentence counts."""
            if self.is_listening or self.is_teaching:
                return
            self.speaker.stop()  # in silent mode an answer may still be on screen
            self._warm()
            self.was_called = True
            self.was_interrupted = False
            self.is_listening = self.hands_free = True
            self.show("listening", words)
            self._finish_when_quiet()

        def _warm(self):
            """Gets the AI and the voice ready while the user is still talking."""
            self.brain.warm()
            if not self.is_silent:
                self.speaker.warm()

        def _finish_when_quiet(self):
            """Waits for a pause after speech, or gives up if nothing is said."""
            self.last_text = time.monotonic()
            self.quiet_timer.start(200)

        def _maybe_finish(self):
            if not self.is_listening:
                return
            needed = settings.get("pause" if self.state.caption else "endSilence")
            waited = time.monotonic() - self.last_text
            # Words arrive late on a slow PC, so trust the microphone, unless the room itself is noisy.
            if waited < needed or (self.listener.quiet_for() < needed and waited < needed + 5):
                return self.quiet_timer.start(100)
            self.is_listening = False
            self.state.level = 0.0
            if self.state.caption:
                self.state.phase = "thinking"
                self.state.changed.emit()
            self.listener.finish(self._heard)

        def _heard(self, words):
            if self.was_called:
                words = wakeword.corrected(words)
            if not words:
                self.deep_next = False
                if not self.announcements and self.brain.foreground:
                    self.show("thinking", self.brain.foreground.prompt)
                else:
                    self.keep_talking = False
                    self.settle(0)
            elif wakeword.is_all(words):
                self.listen(hands_free=True)  # just the name: wait for the request
            elif self._silence(words) or self._halt(words):
                return
            elif thinking.is_only_deep_dive(words):
                self.deep_next = True
                self.report("Deep dive it is. What should I look into?")
                self.keep_talking = not self.is_silent
            else:
                self.ask(words)

        def typed(self, words):
            """Returns False if the request was turned down."""
            self.was_interrupted = self.speaker.is_speaking
            if self._silence(words):
                return True
            if wakeword.halt(words):
                self.speaker.stop()
            return self._halt(words) or self.ask(words, typed=True)

        def _halt(self, words):
            """Handles "stop", "never mind" and "cancel…". Background work only ends if the user clearly means it."""
            halt = wakeword.halt(words)
            if not halt:
                return False
            job, (kind, which) = self.brain.foreground, halt
            if kind == "cancel" and which:
                jobs = [*self.brain.background, *filter(None, [self.brain.foreground])]
                job = next((j for j in reversed(jobs) if set(which.split()) <= set(wakeword.words(j.prompt).split())), None)
                if not job:
                    return False  # "cancel my meeting" is for the AI
            elif kind == "cancel" and not job and not self.was_interrupted and self.brain.background:
                job = self.brain.background[-1]
            self.keep_talking = self.deep_next = False
            if job:
                was_in_background = job.is_background
                self.brain.cancel(job)
                if was_in_background:
                    self.report(f"Okay, I've cancelled this one: {job.prompt}")
                    return True
            self.announcements.clear()  # "stop" means quiet; they are in the conversation
            self.settle(0)
            return True

        def update_standby(self):
            """Listens for the name whenever the assistant is not listening or speaking already."""
            if (settings.get("wakeWord") and settings.get("onboarded")
                    and not (self.is_listening or self.is_teaching or self.speaker.is_speaking and not self.is_silent)):
                self.listener.stand_by()
            else:
                self.listener.leave_standby()

        def teach_name(self):
            """Learns how the recogniser spells the name in this user's voice."""
            if self.is_listening or self.is_teaching or self.speaker.is_speaking:
                return
            self.is_teaching = True
            self.show("listening", f"Say “{settings.name()}”")
            if problem := self.listener.start():
                self.is_teaching = False
                return self.report(problem)
            QTimer.singleShot(3000, lambda: self.is_teaching and self.listener.finish(self._taught))

        def _taught(self, words):
            self.is_teaching = False
            heard = wakeword.words(words)
            if not heard:
                self.show("idle", "I didn't hear anything. Try again.")
            elif len(heard) < 3 or len(heard.split()) > 2:
                self.show("idle", f"I heard “{words}”. Say only my name.")
            else:
                if not wakeword.is_in(heard):
                    settings.learn(heard)
                self.show("idle", f"I heard “{words}”. I'll answer to that.")
            self.settle()

        # Answering

        def _fall_silent(self):
            """Stops speaking and listening, because something was typed."""
            self.speaker.stop()
            if self.is_listening or self.is_teaching:
                self.is_listening = self.is_teaching = False
                self.listener.stop()
            self.keep_talking = False

        def ask(self, words, typed=False):
            """Returns False if the request was turned down."""
            self._fall_silent()
            if len(self.brain.background) + bool(self.brain.foreground) > 3:
                return self._refuse(words, typed, "I've already got four things on the go. Let me finish one first.")
            network = QNetworkInformation.instance()
            if settings.get("provider") != "local" and network and network.reachability() == QNetworkInformation.Reachability.Disconnected:
                return self._refuse(words, typed, "I can't reach the internet right now.")
            if not self.is_silent:
                self.speaker.warm()
            recent = "\n".join(f"{'User' if from_user else 'You'}: {said[:500]}" for from_user, said in self.state.log[-8:])
            self.state.log.append((True, words))
            deep = settings.get("deepDive") or self.deep_next or thinking.asks_for_deep_dive(words)
            self.deep_next, self.state.is_deep = False, deep
            self.show("thinking", words, replacing=typed)  # spoken words are already on screen
            job = self.brain.ask(words, recent, lambda *event: self._handle(*event, typed=typed), deep)
            self._step_aside(job, 15000)
            return True

        def _refuse(self, words, typed, reason):
            if not typed:  # typed words stay in the text box
                self.state.log += [(True, words), (False, reason)]
            self.report(reason)
            return False

        def _handle(self, job, kind, value, typed):
            if kind == "delta":
                job.streamed += value
                if not (job.is_background or self.is_listening):
                    self._speak(job, typed)
            elif kind == "text":
                job.streamed = job.streamed or value
                if value and not job.is_background:  # only a background job's final answer matters
                    self.state.log.append((False, value))
                    if self.is_listening:
                        unsaid = memory.visible(job.streamed, is_complete=True)[job.spoken:]
                        if any(c.isalpha() for c in unsaid):
                            self.announcements.append(unsaid)
                        self.state.changed.emit()
                    else:
                        self._speak(job, typed, is_complete=True)
                job.streamed, job.spoken = "", 0
            elif kind == "tool":
                # Only long work shows its steps.
                if not (job.is_background or self.is_listening or self.speaker.is_speaking) and time.monotonic() - job.started > 8:
                    self.show("thinking", value)
            elif job.is_background and job.is_quiet and not (job.answer or value):
                self.state.log.append((False, f"Done: {job.prompt}"))
                self.state.changed.emit()
            elif job.is_background:
                answer = value or job.answer or f"I've finished: {job.prompt}"
                self.state.log.append((False, answer))
                self.announcements.append(answer)
                self.state.changed.emit()
                if not (self.is_listening or self.is_teaching or self.speaker.is_speaking or self.brain.foreground):
                    self.settle()
                    self.keep_talking = job.is_resumed and self._goes_on(typed)  # it may have asked something
            elif value:
                if said := memory.visible(job.streamed).strip():  # it stopped halfway
                    self.state.log.append((False, said))
                self.state.log.append((False, value))
                self.announcements.append(value) if self.is_listening else self.report(value)
            elif job.is_quiet and not job.answer:  # a simple command: doing it was the answer
                self.state.log.append((False, "Done."))
                self.state.changed.emit()
                if not self.is_listening:
                    self.keep_talking = self._goes_on(typed)
                    self.show("idle", "Done")
                    self.settle(1200)
            elif not job.answer and not self.is_listening:
                self.state.log.append((False, "Got it."))  # it only saved a note
                self.report("Got it.")
            elif not (self.is_listening or self.speaker.is_speaking):
                self.settle()

        def _speak(self, job, typed, is_complete=False):
            """Says the sentences that have arrived, without waiting for the rest of the reply."""
            reply = memory.visible(job.streamed, is_complete)
            end = len(reply) if is_complete else complete_sentences(reply)
            if end <= job.spoken:
                return
            new, is_first, job.spoken = reply[job.spoken:end], not job.spoken, end
            self.keep_talking = self._goes_on(typed)
            self.show("speaking", re.sub(r"[*`]", "", reply[:end]).strip(), replacing=is_first)
            self.speaker.say(new)

        def _step_aside(self, job, delay):
            """Long jobs leave the screen and carry on in the background."""
            def check():
                if self.brain.foreground is not job:
                    return
                if self.is_listening or self.speaker.is_speaking:
                    return self._step_aside(job, 2000)
                self.brain.move_to_background()
                self.keep_talking = False
                self.show("idle", "I'll carry on in the background.")
                self.settle()
            QTimer.singleShot(delay, check)

        def _spoken(self):
            if self.brain.foreground:
                self.state.phase = "thinking"
                self.state.changed.emit()
                self.update_standby()
            else:
                self.settle()

        def report(self, problem):
            self.keep_talking = False
            self.show("speaking", problem)
            self.speaker.say(problem)

        def settle(self, delay=4000):
            """Nothing left to say: give any waiting news, listen for a reply, or leave."""
            if self.announcements:
                news = self.announcements.pop(0)
                self.show("speaking", news)
                return self.speaker.say(news)
            if self.keep_talking:  # the conversation ends when the user stays quiet
                self.keep_talking = False
                return self.listen(hands_free=True)
            self.state.phase = "idle"
            self.state.changed.emit()
            self.hide_timer.start(delay)  # time to finish reading
            self.update_standby()

        def show(self, phase, caption, replacing=True):
            self.hide_timer.stop()
            self.close_timer.stop()
            self.state.phase = phase
            if replacing and caption != self.state.caption:
                self.state.caption_id += 1
            self.state.caption = caption
            self.state.visible = True
            if not self.window.isActiveWindow() and not self.popup.isVisible():
                self.popup.present()
            self.state.changed.emit()
            self.listener.leave_standby() if phase == "speaking" and not self.is_silent else self.update_standby()

        def hide(self, at_once=False):
            if not at_once and self.state.visible and self.popup.is_busy:  # being moved or read
                return self.settle(1500)
            self.state.visible, self.state.phase = False, "idle"
            self.state.changed.emit()
            self.hide_timer.stop()
            self.close_timer.start(800)
            self.update_standby()

        def stop(self):
            """Stops what is on screen. Background tasks carry on; the main window can cancel those."""
            for timer in (self.charge_timer, self.fire_timer, self.quiet_timer):
                timer.stop()
            self.is_listening = self.is_teaching = self.keep_talking = self.deep_next = False
            self.announcements.clear()
            self.listener.stop()
            if self.brain.foreground:
                self.brain.cancel(self.brain.foreground)
            self.speaker.stop()
            self.hide(at_once=True)

        def new_conversation(self):
            self.stop()
            self.brain.new_conversation()
            self.state.log.clear()
            self.state.caption = ""
            self.state.changed.emit()

        def preview_orb(self):
            """Shows the pop-up for a moment while its size or position is being changed."""
            if self.state.phase == "idle" and not self.is_silent:
                self.close_timer.stop()
                self.popup.present()
                self.state.visible = True
                self.settle(2000)

        def preview_voice(self):
            if self.brain.foreground or self.is_listening or self.is_teaching:
                return
            self.speaker.stop()
            line = f"Hi, I'm {settings.name()}. How do I sound?"
            self.show("speaking", line)
            self.speaker.say(line)

    if sys.platform == "win32":  # otherwise the taskbar shows Python's icon
        import ctypes
        ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID("app.eris.assistant")
    qt = QApplication(sys.argv[:1])
    qt.setApplicationName("Eris")
    qt.setStyle("Fusion")
    qt.setQuitOnLastWindowClosed(False)
    qt.styleHints().setColorScheme(Qt.ColorScheme.Dark)
    qt.setWindowIcon(QIcon(str(Path(__file__).with_name("eris.ico"))))

    # Opening Eris again brings up the one already running.
    other = QLocalSocket()
    other.connectToServer("app.eris.assistant")
    if other.waitForConnected(300):
        return
    server = QLocalServer()
    server.setSocketOptions(QLocalServer.SocketOption.UserAccessOption)
    QLocalServer.removeServer("app.eris.assistant")
    server.listen("app.eris.assistant")

    app = App()
    server.newConnection.connect(lambda: (server.nextPendingConnection().close(), app.open_window()))
    qt.aboutToQuit.connect(lambda: (app.brain.cancel_all(), settings.flush()))
    if "--ask" in sys.argv[:-1]:
        app.start_listening()
        app.ask(sys.argv[sys.argv.index("--ask") + 1], typed="--typed" in sys.argv)
    else:
        if settings.get("onboarded"):
            app.start_listening()
        app.open_window()
    qt.exec()


if __name__ == "__main__":
    if "--self-check" in sys.argv:
        self_check()
    elif "--hear" in sys.argv[:-1]:
        hear(sys.argv[sys.argv.index("--hear") + 1])
    else:
        if sys.stderr is None:  # started from the Start menu, so there is no console to print errors to
            settings.folder.mkdir(parents=True, exist_ok=True)
            log = settings.folder / "eris.log"
            is_long = log.exists() and log.stat().st_size > 1_000_000
            sys.stdout = sys.stderr = open(log, "w" if is_long else "a", buffering=1, encoding="utf-8")
        main()

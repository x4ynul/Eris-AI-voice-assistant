"""Eris for Windows. Run with no arguments, or: --self-check, --ask "..." [--typed], --hear speech.wav"""
import os, random, re, subprocess, sys, tempfile, threading, time, uuid
from datetime import datetime, timedelta
from pathlib import Path
from unittest import mock
import brain as thinking
import activity, ahead, backup, box, brainview, branch, briefing, chronos, codex, compare, connections, diary, elements, extensions, fault, fileindex, files, find, forge, guard, health, helping, holdkey, infront, kept, liking, log, look, manner, mark, memory, microphones, microphonetest, moments, overview, palette, permissions, places, portable, privacy, projects, pronunciation, quick, reach, reader, reading, recall, resume, routing, selected, service, settings, skill, suited, summary, takeback, talks, teach, team, timeline, touch, triggers, updates, usage, use, versions, voices, wakeword, wave, worker, workspaces
from brain import Brain
from moments import Remark
from holdkey import HoldGesture, HoldKey, StopKey
from talks import Entry
import provider as ai


def complete_sentences(text):
    """How many characters at the start of a growing reply are finished sentences."""
    ends = [m.end() for m in re.finditer(r"[.!?][\"”’)]*\s", text)]
    return ends[-1] if ends else 0


def phrase_check(file):
    """The same phrases are checked on the Mac, so that both understand people alike."""
    import json
    phrases, wrong = json.loads(file.read_text(encoding="utf-8")), []
    eris = {"name": "Eris", "learned": []}
    silent = lambda text: wakeword.wants_silence(text, "silent mode", **eris)
    checks = {
        "deep dive": thinking.asks_for_deep_dive,
        "no deep dive": lambda text: not thinking.asks_for_deep_dive(text),
        "silent mode on": lambda text: silent(text) is True,
        "silent mode off": lambda text: silent(text) is False,
        "not silent mode": lambda text: silent(text) is None,
        "silent phrase": wakeword.is_good_phrase,
        "no silent phrase": lambda text: not wakeword.is_good_phrase(text),
        "called by name": lambda text: wakeword.is_in(text, **eris),
        "not called by name": lambda text: not wakeword.is_in(text, **eris),
        "stops talking": lambda text: wakeword.halt(text, **eris) == ("quiet", ""),
        "no stop": lambda text: wakeword.halt(text, **eris) is None,
        "unchanged": lambda text: wakeword.corrected(text, **eris) == text,
    }
    private = lambda text: privacy.wants_session(text, **eris)
    checks |= {"private session on": lambda text: private(text) is True, "private session off": lambda text: private(text) is False, "not private session": lambda text: private(text) is None,
               "hides nothing": lambda text: privacy.hide(text) == text}
    assert set(phrases) == {*checks, "corrected", "hides"} and phrases["corrected"] and phrases["hides"], "phrases that nothing checks"
    for kind, is_right in checks.items():
        assert phrases[kind], kind
        wrong += [f"{kind}: {text}" for text in phrases[kind] if not is_right(text)]
    wrong += [f"corrected: {heard}" for heard, meant in phrases["corrected"].items() if wakeword.corrected(heard, **eris) != meant]
    wrong += [f"hides: {privacy.hide(text)}" for text, shown in phrases["hides"].items() if privacy.hide(text) != shown]
    assert not wrong, "\n".join(wrong)
    print("phrases passed")


def self_check():
    from provider import arguments, parse
    assert parse('{"type":"system","subtype":"init","session_id":"a"}') == [("session", "a")]
    assert parse('{"type":"assistant","message":{"content":[{"type":"text","text":"Hi"},'
                 '{"type":"tool_use","name":"Bash","input":{"description":"Open Edge"}}]}}') == [("text", "Hi"), ("tool", "Open Edge")]
    assert parse('{"type":"assistant","error":"x","message":{"content":[{"type":"text","text":"Not logged in"}]}}') == []
    assert parse('{"type":"result","is_error":false,"result":"Hi"}') == [("done", None)]
    assert parse('{"type":"result","is_error":true,"result":"boom"}') == [("done", "boom")]
    assert parse('{"type":"stream_event","event":{"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}}') == [("delta", "Hi")]
    assert "overloaded" in parse('{"type":"result","is_error":true,"result":"API Error: 529 {}"}')[-1][1]
    assert "opus" in arguments("claude", "", deep=True)
    theirs = arguments("chatgpt", 'Say "hi"\\')
    assert theirs[:2] == ["codex", "app-server"] and "features.shell_tool=false" in theirs and r'developer_instructions="Say \"hi\"\\"' in theirs
    for mode in (*settings.MODES, "turbo"):  # the last one is a damaged setting
        with mock.patch.dict(settings._values, mode=mode):
            assert (",Task" in "".join(arguments("claude", "", deep=True))) == (mode != "eco") and settings.mode()["requests"] == {"eco": 1, "performance": 6}.get(mode, 4)
    assert complete_sentences("It's 3.5 miles") == 0 and complete_sentences("Hi. How are") == 4 and complete_sentences("Hi.") == 0
    assert parse("not json") == parse("[]") == []
    assert parse('{"type":"result","is_error":false,"usage":{"input_tokens":4,"cache_creation_input_tokens":20,"cache_read_input_tokens":3134,"output_tokens":13}}'
                 ) == [("used", 37), ("done", None)]
    assert parse('{"type":"assistant","message":{"id":"m","usage":{"input_tokens":4,"cache_creation_input_tokens":20,"cache_read_input_tokens":3134,"output_tokens":13},"content":[]}}'
                 ) == [("size", (37, 3158, "m"))]
    assert parse('{"type":"control_response","response":{"subtype":"success","request_id":"guard"}}') == [("ready", None)]
    assert parse('{"type":"control_request","request_id":"7","request":{"subtype":"hook_callback","input":{"tool_name":"PowerShell","tool_input":{"command":"dir"}}}}'
                 ) == [("step", guard.Step("7", "PowerShell", {"command": "dir"}))]

    assert wakeword.is_in("What's the weather like, Eris?", "Eris", [])
    assert wakeword.is_in("Iris, open Notepad", "Eris", [])
    assert not wakeword.is_in("I flew to Paris with Eric", "Eris", [])
    assert not wakeword.is_in("Iris, open Notepad", "Friday", [])
    assert wakeword.is_in("hey my man do it", "Maimun", ["my man"])
    assert wakeword.is_all("Hey, Eris!", "Eris", []) and not wakeword.is_all("Eris stop", "Eris", [])
    assert wakeword.remainder("Eris, stop that.", "Eris", []) == "stop that"
    assert wakeword.is_in("Hello Zoe", "Zoë", []) and wakeword.is_in("Jarvis, hi", "J.A.R.V.I.S.", [])

    called = lambda text, is_final=True: wakeword.is_called(text, is_final, "Eris", [])
    for text in ("Iris, open Notes", "Hey Ares what's up", "What's the time, Iris?", "Iris, is it raining"):
        assert called(text), text
    for text in ("I gave it to Iris yesterday", "Iris is coming over", "Iris's car", "I love Iris", "Iris called me yesterday"):
        assert not called(text), text
    over = lambda heard, saying="The weather in London is mild today": wakeword.interruption(heard, saying, name="Eris", learned=[])
    assert over("London is mild Eris, what about tomorrow") == 3 == over("the weather in stop") and over("Be quiet.") == 0 and over("okay stop") == 1
    for heard, saying in [("the weather in London", None), ("I'm Eris", "Hi, I'm Eris"), ("stop", "Say stop at any time"), ("the next bus stop", None), ("they didn't stop", None)]:
        assert over(heard, *filter(None, [saying])) is None, heard

    halt = lambda words: wakeword.halt(words, "Eris", [])
    assert halt("Eris, please stop") == halt("stop everything") == halt("cancel all tasks") == ("everything", "")
    assert halt("Never mind.") == halt("That's enough") == ("quiet", "")
    assert halt("cancel that") == ("cancel", "") and halt("cancel the research task") == ("cancel", "research")
    assert halt("What's the next stop?") is None and halt("open Notepad") is None
    assert thinking.is_only_deep_dive("Eris, do a deep dive.") and not thinking.is_only_deep_dive("deep dive on that")

    rex = memory.Note("Rex", ["my dog"], "Border collie. Vet: [[Park Vet]].")
    assert rex.links == ["park vet"]
    assert rex.is_mentioned("How old is my dog?") and not rex.is_mentioned("rexona")
    assert memory.Note("Tax files").is_mentioned("where's my tax file") and memory.Note("C++").is_mentioned("learn c++")
    assert memory.Note("東京").is_mentioned("東京の天気") and not memory.Note("A").is_mentioned("what a day")
    for reply in ('Hi. <remember name="Rex" also="my dog">Collie.</remember>', "Hi. <rem", 'Hi. <remember name="Rex">Bord', 'Hi. <forget name="Rex"/>'):
        assert memory.visible(reply) == "Hi. ", reply
    assert memory.visible('Hi.\n<remember name="X">no end\nBye.', is_complete=True) == "Hi.\n\nBye." and memory.visible("2 < 3") == "2 < 3"

    with tempfile.TemporaryDirectory() as folder:  # a rename to one of its other names must keep the note
        real, memory.folder, settings.folder = (memory.folder, settings.folder), lambda: Path(folder, "none"), Path(folder)
        memory.save(memory.Note("Rex", ["Rexy", "my dog"], "Collie."))
        with mock.patch.object(memory, "_write", lambda note, old: None):  # a rename that fails must not lose the note
            assert memory.absorb('<remember name="Max">Five.</remember><forget name="Rex"/>') is False and [n.name for n in memory.everything()] == ["Rex"]
        assert memory.absorb('<remember name="Rexy">Five.</remember><forget name="Rex"/>')
        assert [(n.name, n.also, n.facts) for n in memory.everything()] == [("Rexy", ["my dog"], "Collie.\nFive.")]
        memory.close()
        memory.folder, settings.folder = real
    health.check_words()
    routing.check()
    service.check()
    compare.check()
    memory.check()
    portable.check()
    backup.check()
    brainview.check()
    for part in (skill, forge, triggers, chronos, places, workspaces, takeback, timeline, kept, versions, summary, moments, briefing, ahead, resume, reading, selected, fault, infront, elements, fileindex, manner, liking, branch, overview, projects, wave, team):
        part.check()

    for reply in ("<quiet/>", "`<quiet/>`.", "<quiet>Done</quiet>"):
        assert memory.visible(reply, is_complete=True) == "", reply
    assert memory.visible("Nine. <quiet", is_complete=True) == "Nine. " and memory.visible("<quiet/>.\n") == "" == memory.visible("<quiet>Done. </quiet>")
    assert memory.visible("<qui") == "" and memory.visible("Hi. <quiet/>") == "Hi. " == memory.visible("Hi. <quiet/>", is_complete=True)

    corrected = lambda text: wakeword.corrected(text, "Eris", [])
    assert corrected("Where is scroll down a bit?") == "Eris, scroll down a bit?" and corrected("Hey Siri, what's the weather?") == "Eris, what's the weather?"
    assert corrected("Aries silent mode") == "Eris, silent mode" and corrected("Paris silent mode") == "Paris silent mode"
    silent = lambda text, phrase="silent mode": wakeword.wants_silence(text, phrase, "Eris", [])
    assert silent("Eris, go dark", "go dark") and silent("stop go dark", "go dark") is False and silent("silent mode", "go dark")
    assert silent("open notes", "notes") is None and silent("turn off silent mode", "silent") is False and silent("hush", "Eris hush")

    hold = HoldGesture()
    assert [hold.update(True, False), hold.update(True, False), hold.update(False, False), hold.update(False, False)] == ["arm", None, "release", None]
    assert [hold.update(True, False), hold.update(True, True)] == ["arm", "release"]
    assert hold.update(True, False) is None  # still held after typing: wait for a fresh press
    if sys.platform == "win32":  # it reads real paths, and asks Windows itself
        import win
        # Not the windows that happen to be open, but web pages with awkward titles.
        pages = [(1, 0, f"{settings.name()} - page", 0, 0), (2, 0, "1234 - page", 0, 0)]
        with mock.patch("win.windows", return_value=pages), mock.patch("win.program_of", return_value="chrome"):
            guard.check()
            permissions.check()
        win.check()
        worker.check()  # its rules know only Windows paths
    import listener, speaker
    for part in (activity, box, holdkey, voices, privacy, codex, log, quick, look, diary, usage, updates, talks, listener, speaker, pronunciation, microphones, microphonetest, reach):
        part.check()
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


def answers(user):
    """What she says when she hears only her name."""
    return [f"Yes, {user}?", f"I'm here, {user}.", f"At your service, {user}."] if user else ["Yes?", "I'm here.", "I'm listening."]


def main():
    from PySide6.QtCore import QFileSystemWatcher, QObject, QTimer, Qt, Signal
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
        is_private = False  # nothing of this conversation is kept
        is_deep = False  # working on a deep dive
        deep_next = False  # the next request is one: "deep dive" was said on its own, or its button pressed
        is_confirming = False  # the key is being held to allow something
        update = None  # a newer version
        problem = None  # with the AI in use: what to show, and the command that solves it if there is one

        def __init__(self):
            super().__init__()
            self.log = []  # talks.Entry
            self.tasks = []  # running in the background
            self.notes = []  # the long-term memory
            self.skills = []  # forge.Kept
            self.shows_skills = False  # the user asked to see them
            self.timeline = None  # what was asked for, to show in the memory window
            self.goal = None  # the entry of the conversation to scroll to
            self.held = []  # moments.Remark: what Eris wanted to say, but not now
            self.hits = ()  # files that were found
            self.acts, self.talks = activity.acts, talks.everything

    def is_offline():
        network = QNetworkInformation.instance()
        return bool(network) and network.reachability() == QNetworkInformation.Reachability.Disconnected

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
            self.timers = quick.Timers(self._ring)
            quick.show_centre = lambda is_open: self.open_window() if is_open else self.window.hide()
            self.is_listening = self.is_teaching = self.hands_free = self.keep_talking = self.opened_by_charge = False
            self.dictated = None
            self.last_answer = ""
            self.announcements = []  # answers that arrived while the user was talking or being answered
            self.calendar = ahead.Calendar(self.remark, self.post)
            self.aloud = {}  # what to say for an announcement instead of its text. Empty: nothing
            self.rings = []  # timers that went off; unlike other news, "stop" doesn't drop them
            self.asked = None  # the approval on screen
            self.tried_at = 0.0  # when it last tried to say what waits
            self.is_stopping = False
            self.looking = 0  # changes when a picture that is still being taken is no longer wanted
            self.last_text = 0.0
            self.was_interrupted = False  # the user started talking over an answer
            self.was_called = False  # by name, not with the key or in the course of a conversation
            self.is_silent = False
            self.question = None  # (what to do with the answer, when it was asked)
            self.found = None  # the entry that the list of files belongs to: "the second one" means it only as long as nothing else was said
            self.has_offered_index, self.to_read = False, ""  # to_read: what was asked about one of them, if it isn't to be opened
            self.is_offer = False  # the question is one that only a yes answers
            later = lambda seconds, action: QTimer.singleShot(int(seconds * 1000), action) if seconds else self.post(action)  # without a delay it may come from another thread
            self.worker, self.triggers = worker.Worker(self.brain, self.timers, later), triggers.Triggers(later)
            self.folders = QFileSystemWatcher(self.state)
            self.front = infront.InFront(self)

            once = lambda action: QTimer(self.state, singleShot=True, timeout=action)
            self.hide_timer, self.close_timer = once(self.hide), once(lambda: self.popup.hide())
            self.charge_timer, self.fire_timer = once(self._charge), once(lambda: self.listen(hands_free=False))
            self.confirm_timer = once(self._confirmed)
            self.quiet_timer = once(self._maybe_finish)

            self.speaker.on_start = lambda: (microphonetest.now.stop(), self.update_standby())
            microphonetest.now.may_start, microphonetest.now.on_end = self._may_test, self.update_standby
            self.speaker.on_idle = self._spoken
            self.speaker.on_level = self._voice_level
            self.has_voice_failed = False
            self.speaker.on_failure = self._voice_failed
            self.listener.on_level = lambda level: self.is_listening and self._level(level)
            self.listener.on_text = self._hearing
            self.listener.on_wake = self._woke
            self.listener.on_failure = self._cannot_hear
            self.listener.on_retry = self.update_standby
            self.listener.on_interrupt = lambda words: self._woke(words, is_interrupting=True)
            self.listener.saying = lambda: self.speaker.saying
            self.brain.on_background_change = self._tasks_changed
            self.brain.on_memory_change = self.refresh_notes
            self.brain.on_approvals_change = self._approvals_changed
            self._checked_ai, self._checked_at = None, 0.0
            self.brain.is_offline = is_offline
            health.on_change = self._show_health
            activity.on_change = lambda: (self._set("acts", activity.acts), helping.saw(activity.acts[-1] if activity.acts else None))
            activity.on_take_back = self.refresh_notes
            activity.tidy()
            box.start()
            permissions.on_change = lambda: self._set("grants", permissions.valid())
            connections.on_change = lambda: self.post(use.tidy)  # it may come from the thread that waits for a server
            talks.on_failure = lambda problem: self.post(lambda: self.remark(Remark("trouble", "I couldn't save this conversation. It will be gone when I quit.")))
            memory.on_failure = lambda problem: self.post(lambda: self.remark(Remark("trouble", problem)))
            talks.on_delete, talks.on_gone = self.brain.forget, kept.forget
            talks.on_change = lambda: self._set("talks", talks.everything)

            QNetworkInformation.loadDefaultBackend()
            self.orb_popup, self.pane = PopUp(self.state, self.stop), Pane(self.state, self.stop)
            self.button = FloatingButton(self.state, self._button_clicked, [
                ("Open", self.open_window), ("Leave silent mode", lambda: self.set_silent(False))])
            self.stop_key = StopKey(lambda: self.post(self._stop_pressed))
            self.reach_key = reach.ReachKey(lambda: self.post(self._reached))
            self.reach_key.use(settings.get("reachKey"))
            self.window = MainWindow(self)
            self.key = HoldKey(self._armed, self._released)
            self.key_timer = QTimer(self.state, interval=70, timeout=self.key.poll)
            QTimer(self.state, interval=1000, timeout=self._check).start()
            QTimer(self.state, interval=6 * 60 * 60 * 1000, timeout=lambda: privacy.apply(privacy.confirmed_date())).start()
            privacy.apply(privacy.confirmed_date())
            QTimer(self.state, interval=24 * 60 * 60 * 1000, timeout=self.look_for_updates).start()

            self.tray = QSystemTrayIcon(qt.windowIcon(), self.state)
            self.menu = QMenu()
            self.menu.addAction("Open", self.open_window)
            self.menu.addAction("Hold Ctrl to talk").setEnabled(False)
            self.menu.addSeparator()
            self.menu.addAction("Stop everything" + ("\tCtrl+Alt+Esc" if self.stop_key.is_on else ""), self.stop_everything)
            self.silent_action = self.menu.addAction("Silent mode", lambda: self.set_silent(not self.is_silent))
            self.silent_action.setCheckable(True)
            self.private_action = self.menu.addAction("Private session", lambda: self.set_private(not privacy.is_on))
            self.private_action.setCheckable(True)
            self.menu.addAction("Quit", qt.quit)
            self.tray.setContextMenu(self.menu)
            self.tray.setToolTip(settings.name())
            self.tray.activated.connect(
                lambda reason: reason == QSystemTrayIcon.ActivationReason.Trigger and self.open_window())
            self.tray.messageClicked.connect(self.open_window)
            self.tray.show()
            self.apply_silent(is_starting=True)
            self._begin_skills()
            quick.installed()  # finds the apps ahead of the first request
            if sys.platform == "win32":
                threading.Thread(target=quick.look_for_brightness, daemon=True).start()
            self.look_for_updates()

        # Starting up

        def _check(self):
            settings.flush()
            for part in (self.listener, self.brain, self.speaker, self.timers):
                part.check()
            self._check_ai()
            if self.is_skilled:
                self.triggers.tick()
                self._try_again()
                self.calendar.tick()
            fileindex.index.look_again()

        def _check_ai(self):
            """Finds out whether the AI can answer before the user needs it."""
            provider = settings.get("provider")
            if provider not in ai.PROVIDERS or not settings.get("onboarded"):
                return
            now = provider, settings.get(provider + "Model"), provider == "custom" and (settings.get("serviceAddress"), service.changes)
            is_waiting = any(known.command is not None for known in health.problems.values()) and self.window.isVisible()  # the user may be solving it in PowerShell
            if now != self._checked_ai or is_waiting and time.monotonic() - self._checked_at > (30 if health.problem("custom") else 8):
                self._checked_ai, self._checked_at = now, time.monotonic()
                health.check(provider, self.post)
                if provider != "local" and ai.find("ollama"):
                    health.check("local", self.post)  # for what is private
                if provider != "custom" and service.is_here():
                    health.check("custom", self.post)
            self._show_health()

        def _show_health(self):
            if (notice := health.notice(settings.get("provider")) if settings.get("provider") in ai.PROVIDERS else None) != self.state.problem:
                self._set("problem", notice)

        def look_for_updates(self):
            updates.look(self.post, lambda version: self._set("update", version))

        def start_listening(self):
            self.key_timer.start()
            self.keep_ready()
            self.update_standby()

        def _take_back(self, words):
            """"Undo all of that": what the last request changed. More than one change, or not the last thing done, is shown first."""
            if not takeback.is_meant(words):
                return False
            if not (whole := takeback.latest()):
                return self._reply(words, takeback.nothing())
            if any(job and job.group == whole.group for job in (self.brain.foreground, *self.brain.background)):
                return self._reply(words, "I'm still at work on that. Say “stop everything” first, then I can take it back.")
            done = lambda: self.brain.tell("The user took back what an earlier request had changed: the app put the files and notes back, so look again before you rely on them")
            if not whole.needs_ok():
                done()
                return self._reply(words, whole.take_back())
            self._fall_silent()
            self._add(Entry(True, words))

            def answered(is_allowed, span):
                if is_allowed:
                    done()
                    self.tell(whole.take_back())
            self._put(thinking.Job(words, False), whole.concern, whole.detail, answered)
            self.ask_for_consent()
            return True

        # Skills

        BY_USER = "You started it"
        is_skilled = False  # whether what was going on before has been picked up

        def _begin_skills(self):
            forge.on_failure = lambda problem: self.post(lambda: self.remark(Remark("trouble", problem)))
            chronos.on_failure = lambda problem: self.post(lambda: self.remark(Remark("trouble", problem)))

            def changed():
                self._set("skills", forge.everything())
                self.triggers.refresh()
            forge.on_change = changed

            def asks():
                if self.state.phase == "idle" or self.state.phase != "asking" and not self.brain.foreground and not self.speaker.is_speaking:
                    self.ask_for_consent()
            self.brain.on_ask, self.brain.on_draft = asks, self._drafted
            self.worker.say = lambda news, run: self.remark(Remark("schedule", news)) if run.is_by_itself else self.tell(news)
            self.worker.finished = self._skill_finished
            self.worker.set_silent = self.set_silent
            self.worker.on_end = lambda run, was_stopped: self.triggers.ended(run.skill.id, was_stopped)
            self.triggers.start = lambda kept, values, reason: self.worker.start(kept.skill, values, reason)
            self.triggers.is_running = lambda id: any(run.skill.id == id for run in self.worker.runs)
            self.triggers.missed = lambda news: self.remark(Remark("schedule", news))
            self.triggers.due = lambda news: self.remark(Remark("reminder", news))
            self.triggers.on_folders = self._watch
            self.folders.directoryChanged.connect(lambda folder: self.triggers.look(skill.where(folder)))

            def begin():  # the window and the voice come first
                self.is_skilled = True
                self._set("skills", forge.everything())
                for news in self.timers.load():
                    self.remark(Remark("timer", news))
                self.worker.resume()
                self.triggers.refresh()
                self.triggers.resume()
                if folders := fileindex.chosen():
                    fileindex.index.begin(folders)
            if "--ask" not in sys.argv:
                QTimer.singleShot(3000, begin)

        def _watch(self, folders):
            now = set(self.folders.directories())
            if gone := now - set(folders):
                self.folders.removePaths(list(gone))
            if new := set(folders) - now:
                self.folders.addPaths(list(new))

        def quit(self):
            self.worker.is_quitting = True  # what is ended now goes on after the restart
            summary.untell()
            self.brain.cancel_all()
            connections.close()

        def _skill_finished(self, run, problem):
            if problem:
                news = f"I stopped “{run.skill.name}”: {problem}."
                return self.remark(Remark("schedule", news)) if run.is_by_itself or run.is_resumed else self.tell(news)
            if run.is_resumed:
                return self.remark(Remark("schedule", f"I was closed in the middle of “{run.skill.name}”, and have finished it now."))
            if run.reason != self.BY_USER or run.has_spoken:
                return
            self._add(Entry(False, f"Done: {run.skill.name}."))
            if (self.state.phase == "idle" or self.state.phase == "thinking" and not self.brain.foreground) and not self.is_listening:
                self.show("idle", "Done")
                self.settle(1200)

        def _skill(self, words, typed=False):
            """Something about skills that needs no AI, or needs it in a certain form."""
            if self.question:
                (go_on, at), self.question = self.question, None
                said = wakeword.words(words)
                if said in ("no", "nothing", "never mind", "nevermind", "cancel", "forget it", "leave it", "no thanks", "no thank you"):
                    return self._reply(words, "All right, I left it.")
                # Another request instead of an answer.
                is_yes = wakeword.remainder(words) in resume.YES
                is_other = not is_yes and (teach.is_taken(said) or teach.wish(words) or re.match(r"(?:what|how|why|who|when|where|which|is|are|can|could|do|does)\b", words, re.I))
                if time.monotonic() - at < 120 and not is_other and (is_yes or not self.is_offer):  # only a yes answers an offer
                    go_on(words)
                    return True
            wish = teach.wish(words)
            if not wish:
                return self._workspace(words)
            kind, *given = wish
            kept = forge.by_id(given[0]) if kind in ("run", "delete", "turn", "rehearse") else None
            if kind == "run":
                self.run_skill(kept, given[1], words, typed)
            elif kind == "learn":
                self._propose(given[0], words)
            elif kind == "remember":
                return self._remember(words, given[0], typed)
            elif kind in ("design", "plan"):
                around = f" {wakeword.words(words)} "
                named = [one.skill for one in forge.everything() if f" {wakeword.words(one.skill.name)} " in around]
                return self.ask(words, typed, advice=teach.instructions(kind, max(named, key=lambda one: len(one.name), default=None)))
            elif kind == "show":
                if not forge.everything():
                    return self._reply(words, "I haven't learned any skills yet. Teach me one, like: when I say movie time, dim the screen and turn on silent mode.")
                self._fall_silent()
                self.stop()
                self.open_window()
                self._set("shows_skills", True)
            elif kind == "delete":
                self._fall_silent()

                def answered(is_allowed, span):
                    if is_allowed and forge.delete(kept.id):
                        self.tell(f"“{kept.skill.name}” is gone.")
                self._put(thinking.Job(words, False), f"delete the skill “{kept.skill.name}”", kept.skill.words, answered)
                self.ask_for_consent()
            elif kind == "turn":
                forge.turn(kept.id, given[1])
                return self._reply(words, f"“{kept.skill.name}” is {'on' if given[1] else 'off'}.")
            else:
                self._add(Entry(True, words), Entry(False, f"This is what “{kept.skill.name}” would do now:\n{worker.rehearsal(kept.skill)}"))
                self._fall_silent()
                self.report("Nothing was done. What it would do now is in the conversation.")
            return True

        def _look_back(self, words, typed=False):
            """"What did I do yesterday?": what the app has kept answers that, without the AI."""
            if self._resume(words, typed) or self._branch(words, typed):
                return True
            wish = timeline.wish(words)
            if wish:
                helping.did("day")
            if wish and wish.kind in versions.KINDS:
                self._fall_silent()
                turn, notes, acts = self.looking, memory.everything(), activity.acts

                def done(reply, saved):
                    versions.note(saved)
                    if turn == self.looking:
                        return self._replied(words, reply, typed)
                    self._enter(words, reply)  # something else came first

                def work():
                    came = versions.answer(wish, words, notes, acts)
                    self.post(lambda: done(*came))
                threading.Thread(target=work, daemon=True).start()
                return True
            return bool(wish) and self._replied(words, timeline.reply(wish, words), typed)

        def _open_tasks(self):
            return [resume.task(job.prompt, job.in_private) for job in self.state.tasks]

        def _resume(self, words, typed):
            """"Where were we?\""""
            if not resume.is_meant(words):
                return False
            talk = resume.last()
            is_here = bool(talk) and talk.id == talks.current
            if is_here:
                talks.touch()  # the next request belongs to it, however long the break was
                if resume.is_to_continue(words):
                    return False
            topic, project = talk and resume.topic(talk), resume.project(timeline.events(None, time.time() - 30 * 86400, float("inf")))
            tasks, waiting = self._open_tasks(), len(self.brain.approvals)
            said, offer = resume.text(topic, is_here, project, tasks, waiting), None
            place = resume.workspace(topic and not topic.is_private and topic.project or project and project.project or "")
            if waiting:
                pass  # a yes would be for those
            elif talk and not is_here:
                offer, said = lambda _: self._reopen(talk.id, place, typed), said + " Shall I open that conversation again?"
            elif place:
                offer, said = lambda _: self._open_place(place, typed), said + f" Shall I open your {place.name} setup?"
            self._reply(words, said)
            if offer:
                self._wait_for(offer, typed)
            return True

        def _branch(self, words, typed):
            """"Go back to when we talked about the budget and try another way.\""""
            found = branch.reply(words)
            if not found:
                return False
            if isinstance(found, str):
                return self._reply(words, found)
            self._fall_silent()
            self.open_talk(*found)
            self.brain.tell(branch.NOTE)
            self.report(branch.DONE)
            self.keep_talking = not typed and not self.is_silent
            return True

        def _wait_for(self, offer, typed):
            self.question, self.is_offer = (offer, time.monotonic()), True
            self.keep_talking = not typed and not self.is_silent

        def _reopen(self, id, place, typed):
            self._fall_silent()
            talk = next((one for one in talks.everything if one.id == id), None)
            if not talk:
                return self.report("That conversation is gone.")
            self.open_talk(talk)
            self.report("Here it is." + (f" Shall I open your {place.name} setup, too?" if place else ""))
            if place:
                self._wait_for(lambda _: self._open_place(place, typed), typed)

        def _open_place(self, place, typed):
            if not self._quick(f"open my {place.name} setup", typed):
                self.report(f"I couldn't open “{place.name}”.")

        def open_bookmark(self, item):
            self.open_talk(kept.talk(item))
            self._set("goal", kept.place(item)[1])

        def _enter(self, words, reply):
            both = Entry(True, words, is_secret=reply.is_private), Entry(False, reply.text, is_secret=reply.is_private, is_outside=reply.is_outside)
            if reply.is_private:  # it isn't to be kept as plain text
                for entry in both:
                    talks.leave_out(entry)
            self._add(*both)

        def _replied(self, words, reply, typed):
            self._fall_silent()
            if reply.go:
                self.open_bookmark(reply.go)
                self.open_window()
                self.window.chat_button.setChecked(True)
                return True
            self._enter(words, reply)
            self.report(reply.text)
            if not reply.is_private and not reply.is_outside:
                self.brain.tell(f"Meanwhile the app itself handled “{words}”: {reply.text}")
            if reply.offer:
                self._wait_for(lambda said: self._offered(said, reply.offer), typed)
            if reply.look:
                self.open_window()
                self._set("timeline", reply.look)
            return True

        def _connections(self, words, typed=False):
            """"What can Notion do?", "disconnect Notion". And "say Nguyen as Win", "shorter next time"."""
            if said := pronunciation.reply(words):
                return self._replied(words, timeline.Reply(said), typed)
            if said := liking.reply(words, next((one for one in reversed(self.state.log) if not one.from_user), None)):
                return self._replied(words, timeline.Reply(said), typed)
            found = use.reply(words)
            return bool(found) and self._replied(words, timeline.Reply(found[0], is_outside=found[1]), typed)

        def _workspace(self, words):
            """"Save this as my podcast setup". To open one is an everyday command."""
            return self._carry_out(workspaces.reply(words), words)

        def _files(self, words, typed=False):
            """"Index my Documents folder", "find the contract with the landlord"."""
            hits = self.state.hits
            if hits and self.state.log and self.state.log[-1] is self.found and (pick := find.picked(words, len(hits), resume.YES)):
                at, is_to_read = pick
                if is_to_read or self.to_read:
                    request = words if is_to_read else self.to_read
                    return self._work(words, typed, lambda: find.read(hits[at].path, request))
                self._fall_silent()
                self._add(Entry(True, words))
                self._set("hits", hits)
                self.open_file(hits[at], heard=words)
                return True
            wish = find.wish(words)
            if not wish:
                return False
            if reply := find.reply(wish):
                return self._carry_out(reply, words)
            if not fileindex.chosen() and (wish.kind == "read" or wish.kind == "find" and (not wish.is_sure or self.has_offered_index)):
                return False
            may_offer, notes = not self.has_offered_index, memory.everything()
            return self._work(words, typed, lambda: find.outcome(wish, words, notes=notes, may_offer=may_offer))

        def _work(self, words, typed, look):
            """Files can be slow, so nothing waits for them."""
            request = self.to_read
            self._fall_silent()
            self.show("thinking", words, replacing=typed)
            turn = self.looking

            def work():
                outcome = look()
                self.post(lambda: turn == self.looking and self._finish(outcome, words, request, typed))  # else something else came first
            threading.Thread(target=work, daemon=True).start()
            return True

        def _finish(self, outcome, words, request, typed):
            kind, *given = outcome
            self.to_read = ""
            if kind == "ai":
                self._quick(words, typed) or self.front.asked(words, typed=typed) or self._touch(words, typed=typed) or self._look(words, typed) or self.ask(words, typed)
            elif kind == "read":
                data, path = given
                activity.add(words, "Read a file", path)
                # "The second one" alone doesn't say what was wanted.
                self.ask(words, typed, read=f"The user was asked which file they mean by “{request}”. Answer that. {data}" if request else data)
            elif kind == "compared":
                self._fall_silent()
                self._enter(words, timeline.Reply(given[0], is_private=True, is_outside=True))  # what the files say isn't kept
                self.open_window()
                self.window.chat_button.setChecked(True)
                self.report(given[1])
            else:
                answer = given[0]
                self._replied(words, timeline.Reply(answer.text, is_private=any(recall.is_sensitive(hit.name) for hit in answer.hits), is_outside=bool(answer.hits)), typed)
                if answer.offers_index:
                    self.has_offered_index = True
                    self._wait_for(lambda _: self._files(find.FOLDER_TO_OFFER, typed), typed)
                if answer.hits:
                    self.found, self.to_read = self.state.log[-1], words if answer.is_to_read else ""
                    self._set("hits", answer.hits)
                    self.keep_talking = not typed and not self.is_silent
                    if len(answer.hits) > 1:
                        self.open_window()

        def open_file(self, hit, in_folder=False, heard="The list of files"):
            """Asks first if it could run something."""
            def go():
                is_there = is_done = os.path.exists(hit.path)
                if is_there:
                    try:
                        if in_folder:
                            subprocess.Popen(f'explorer /select,"{hit.path}"')
                        else:
                            os.startfile(hit.path)
                    except OSError:
                        is_done = False
                activity.add(heard, "Showed a file in its folder" if in_folder else "Opened a file", hit.path, is_held=not is_done)
                said = ("Here it is." if in_folder else f"I opened “{hit.name}”.") if is_done else f"Nothing on this PC opens “{hit.name}”." if is_there else f"“{hit.name}” is gone."
                self.found = Entry(False, said, is_outside=True)
                self._add(self.found)
                self.show("idle", said)
                self.settle(2000)
            concern = None if in_folder else find.concern(hit.path)
            if not concern:
                return go()
            self._put(thinking.Job(heard, False), concern, hit.path, lambda is_allowed, span: is_allowed and go())
            self.ask_for_consent()

        def _carry_out(self, reply, words):
            kind, *given = reply or [None]
            if kind == "say":
                return self._reply(words, given[0])
            if kind == "show":
                self._fall_silent()
                self.stop()
                self.open_window()
                self._set("shows_skills", True)
            elif kind == "ask":
                concern, detail, then = given
                self._fall_silent()
                self._add(Entry(True, words))
                self._put(thinking.Job(words, False), concern, detail, lambda is_allowed, span: (news := then(is_allowed)) and self.tell(news))
                self.ask_for_consent()
            return bool(kind)

        def _offered(self, said, note):
            is_kept = activity.change_notes("Something private", lambda: memory.save(note))
            self.refresh_notes()
            self._reply(said, "Kept as a private note." if is_kept else "I couldn't save it.")

        def _reply(self, words, reply):
            self._fall_silent()
            self._add(Entry(True, words), Entry(False, reply))
            self.report(reply)
            return True

        def _put(self, job, concern, detail, answered, level=2):
            approval = guard.Approval(job, concern, detail, answered, level)
            approval.is_about_note = True
            self.brain.ask_user(approval)

        def _remember(self, words, name, typed):
            found = teach.lately()
            if not found:
                return self._reply(words, "I haven't done anything in the last hour that I could remember.")
            heard, did = found
            steps = teach.steps(heard)
            if not steps:
                return self.ask(words, typed, advice=teach.instructions("remember", did=did))

            def named(said):
                name = memory.clean(said)
                self._propose(skill.Skill(skill.capital(name), steps, phrases=[] if teach.problem(name) else [name]), words)
            if name:
                named(name)
                return True
            self._reply(words, "What should I call it?")
            self.question, self.is_offer = (named, time.monotonic()), False
            self.keep_talking = not typed and not self.is_silent
            return True

        def run_skill(self, kept, values, heard, typed):
            self._fall_silent()
            name = kept.skill.name
            if not kept.is_ready:
                return self.report(f"“{name}” is switched off." if kept.is_approved else f"“{name}” isn't approved yet. Look at its steps under Skills in the command centre first.")
            if missing := next((one for one in kept.skill.inputs if one.name not in values and one.value is None), None):
                self.report(missing.question or f"Which {missing.name}?")
                self.question, self.is_offer = (lambda said: self.run_skill(kept, {**values, missing.name: said.strip(" .!?")}, said, typed), time.monotonic()), False
                self.keep_talking = not typed and not self.is_silent
                return
            self._add(Entry(True, heard))
            self.show("thinking", name)
            if problem := self.worker.start(kept.skill, values, self.BY_USER):
                return self.report(problem)
            if not values:
                self._offer_routine(kept.skill)

            def leave():  # a long one goes on in the background
                if self.state.phase == "thinking" and not (self.brain.foreground or self.is_listening or self.speaker.is_speaking):
                    self.settle(0)
            QTimer.singleShot(2000, leave)

        def _propose(self, new, heard, is_doubtful=False, job=None):
            """Shows a new skill with all of its steps. It is saved if the user allows it, and not before."""
            if not job:
                self._fall_silent()
                self._add(Entry(True, heard))
            if privacy.is_on:
                return self.report("This is a private session, so I can't keep a skill.")
            if problem := new.problem or teach.clash(new):
                self.brain.tell(f"The app didn't take the skill: {problem}")
                return self.tell(f"I can't save that skill yet: {problem}")
            old = forge.by_id(new.id)
            is_same = old and old.skill.name == new.name
            detail = (("This changes a skill you have.\n" if is_same else f"This replaces your skill “{old.skill.name}”.\n") if old else "") + (self.DOUBTFUL if is_doubtful else "") + new.words

            def answered(is_allowed, span):
                activity.add(heard, "Saved a skill" if is_allowed else "Held back: a new skill", new.name, is_held=not is_allowed, level=2)
                if is_allowed and forge.save(new, "ai" if job else "you", is_approved=True):
                    self.brain.tell(f"The user approved the skill “{new.name}”, and the app saved it")
                    self.tell("Learned. " + (f"Say “{new.phrases[0]}” to start it." if new.phrases else f"It starts {new.starts[0]}." if new.starts else f"Say “run {new.name}” to start it."))
            self._put(job or thinking.Job(heard, False), f"{'change' if is_same else 'save'} the skill “{new.name}”" if is_same or not old else f"replace the skill “{old.skill.name}” with “{new.name}”", detail, answered)
            if not job:
                self.ask_for_consent()
        DOUBTFUL = "It was made after reading pages, files or messages, so look at it closely.\n"

        def _drafted(self, text, is_once, job, is_doubtful):
            """The AI wrote a skill, or split a task into parts."""
            try:
                new = skill.read(text)
            except skill.Problem as problem:
                if not job.was_corrected:
                    return str(problem)
                self.brain.tell(f"The app didn't take the skill you wrote: {problem} Write it again correctly if the user still wants it")
                return self.tell(f"I made a mistake in that skill: {problem} Say “try again” and I'll correct it.")
            if not is_once:
                return self._propose(new, job.prompt, is_doubtful, job)

            def answered(is_allowed, span):  # agreed to as a plan: whatever would need an OK still does
                if is_allowed and (problem := self.worker.start(new, reason=job.prompt, is_approved=False)):
                    self.tell(problem)
            self._put(job, f"start these {len(new.steps)} parts", (self.DOUBTFUL if is_doubtful else "") + new.words, answered, level=1)

        def _offer_routine(self, one):
            """Nothing is noted unless the user wants such suggestions."""
            if one.schedule or one.event or moments.decide("routine", set()) == "no":
                return
            if (schedule := forge.routine(one.id)) and (text := ahead.suggestion(one, schedule)):
                QTimer.singleShot(1000, lambda: self.remark(Remark("routine", text, until=datetime.now() + timedelta(hours=1))))

        def _offer_skill(self, words):
            """After the same request for the third time."""
            if forge.is_habit(words):
                QTimer.singleShot(1000, lambda: self.remark(Remark(
                    "habit", "By the way, that's the third time you've asked for this. Say “remember how you did that”, and I'll make it a skill.", until=datetime.now() + timedelta(hours=1))))

        def begin(self):
            """The first-launch questions have been answered."""
            settings.put("onboarded", True)
            settings.put("tourOpen", True)
            self.window.rebuild()
            self.apply_silent(is_starting=True)
            self.tray.setToolTip(settings.name())
            self.start_listening()
            self.look_for_updates()
            user = settings.get("userName")
            # Telling the time needs no AI, so this tries only the key, the microphone, the recognition and the voice.
            trial = (f"Try me: say, {settings.name()}, what time is it?" if settings.get("wakeWord") else
                     "Try me: hold the Control key for two seconds, then ask me what time it is.")
            hello = f"Hi{', ' + user if user else ''}. I'm {settings.name()}. {trial}"
            self.show("speaking", hello)
            self.speaker.say(hello)

        def open_window(self):
            self.brain.wake_approvals()
            self.popup.hide()  # one orb at a time
            self.window.showNormal()
            self.window.raise_()
            self.window.activateWindow()
            if self.state.phase == "idle":
                self.ask_for_consent()

        def _reached(self):
            if settings.get("onboarded"):
                self.open_window()
                self.window.find(show=True)

        def notify(self, kind):
            """kind: of the remark, None for a question. moments has decided before that it is shown."""
            is_seen = self.window.isVisible() and not self.window.isMinimized() and self.window.windowHandle().isExposed()
            if words := reach.notice(kind, is_seen):
                self.tray.showMessage(settings.name(), words, QSystemTrayIcon.MessageIcon.NoIcon)

        def _set(self, name, value):
            setattr(self.state, name, value)
            self.state.changed.emit()

        def _level(self, level):
            self.state.level = level

        def _voice_level(self, level):
            if level > 0:
                activity.reached("voice", is_end=True)
            self._level(level)

        def _tasks_changed(self):
            self._set("tasks", [job for job in self.brain.background if not job.parent])

        def refresh_notes(self):
            self._set("notes", memory.everything())
            if self.is_skilled and settings.get("remindDeadlines"):
                self.triggers.plan()  # a date may be new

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

        def keep_ready(self):
            """In Performance mode the voice is always loaded."""
            if settings.get("mode") == "performance" and settings.get("onboarded") and not self.is_silent:
                self.speaker.warm()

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
            self.keep_ready()
            self.button.present() if on else self.button.hide()
            if is_starting:
                return
            if self.is_listening or self.is_teaching or self.brain.foreground:  # carry on in the other pop-up
                if was_visible and not self.window.isActiveWindow():
                    self.popup.present()
                self.update_standby()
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
                if self.ask_for_consent():
                    return True
                self.show("thinking" if self.brain.foreground else "idle",
                          f"Silent mode is already on. Say “turn off {wakeword.silent_phrase()}” to leave it." if on else "Silent mode is already off.")
                if not self.brain.foreground:
                    self.settle(3000)
            else:
                self.brain.move_to_background()  # whatever it was doing may finish
                self.set_silent(on)
            return True

        def set_private(self, on):
            """Both ways begin a new conversation, so nothing gets from one side to the other."""
            if on != privacy.is_on:
                self.brain.move_to_background() if on else self.brain.end_private()  # what was asked before may finish
                if not on:
                    self.timers.end_private()
                    self.rings.clear()  # they can name one
                self.brain.decline_notes()
                if self.state.phase == "asking":
                    self.state.phase = "idle"  # a question of the other side goes on waiting
                self.stop()
                self._clear_log()
                self.brain.disconnect()
                privacy.is_on = self.state.is_private = on
                if on:
                    connections.close()
                if not on:
                    activity.end_private()
                    activity.forget_errors()
                self.triggers.refresh()
                self.show("idle", "This is a private session. I'll keep nothing of it." if on else "The private session is over, and nothing of it was kept.")
                self.settle(3000)
            self.private_action.setChecked(on)
            self.window.private_changed()

        def _privately(self, words):
            """"Start a private session", handled here because the AI can't."""
            on = privacy.wants_session(words)
            if on is None:
                return False
            if on == privacy.is_on:
                self._fall_silent()
                self.show("thinking" if self.brain.foreground else "idle", "This already is a private session." if on else "This isn't a private session.")
                if not self.brain.foreground:
                    self.settle(3000)
            else:
                self.set_private(on)
            return True

        def _button_clicked(self):
            if self.state.phase == "idle" or self.is_reading:
                self.listen(hands_free=True)
            else:
                self.stop()

        def _goes_on(self, typed):
            """Whether to listen for a reply after an answer. While reading, the microphone would only be in the way."""
            return not typed and settings.get("keepListening") and not self.is_silent

        # Consent

        def ask_for_consent(self):
            """Shows the oldest action that needs consent. Returns False if there is none, or the user is busy talking."""
            if self.is_listening or self.is_teaching or not (approval := self.brain.asking):
                return False
            if approval.is_about_note and (self.rings or self.announcements):
                return False  # the answer comes first
            if self.asked is not approval or self.state.phase != "asking":
                approval.shown_at = time.monotonic()
            self.asked = approval
            refuse = (f"say “{settings.name()}, no”" if settings.get("wakeWord") else
                      "click the cross to refuse" if self.is_silent else "click the orb to refuse")
            detail = " ".join(approval.detail.split())
            if len(detail) > 180:  # both ends of a long command, so that nothing hides at the end
                detail = f"{detail[:110]} … ({len(detail) - 175} more) … {detail[-65:]}"
            self.show("asking", f"OK to {approval.concern}?\n" + (f"It is too long to show here.\nHold Ctrl to read it, or {refuse}."
                                                                  if approval.is_long else f"{detail}\nHold Ctrl to allow, or {refuse}."))
            if not approval.was_announced:
                approval.was_announced = True
                QTimer.singleShot(reach.PATIENCE * 1000, lambda: approval in self.brain.approvals and self.notify(None))
                self.speaker.stop()
                if not self.is_silent and not (approval.job.is_by_itself and moments.is_blocked()):
                    # Without its name, or it could not tell the user's "no" from its own voice.
                    self.speaker.say(f"I need your okay to {approval.concern}. Hold the Control key to {'read' if approval.is_long else 'allow'} it, or "
                                     f"{'say my name and no' if settings.get('wakeWord') else refuse}.")
            return True

        def _approvals_changed(self):
            """Answered, cancelled or too late: go on with what was happening."""
            self.state.changed.emit()  # the activity counts them
            if self.is_stopping or self.state.phase != "asking" or self.brain.asking and self.brain.asking is self.asked:
                return
            self._stop_confirming()
            self.speaker.stop()
            if self.brain.foreground and not self.brain.asking:
                self.show("thinking", self.brain.foreground.prompt)
            else:
                self.settle(0)

        def answer(self, is_allowed, span=None):
            if self.asked:
                self.brain.reply(is_allowed, self.asked, span)

        def allow(self, span=None):
            """The button. A double click must not also allow the next question, unseen."""
            if self.asked and time.monotonic() - self.asked.shown_at > 1:
                self.answer(True, span)

        def _confirmed(self):
            if self.state.is_confirming:
                self.state.is_confirming = False
                self.answer(True)

        def _stop_confirming(self):
            self.confirm_timer.stop()
            if self.state.is_confirming:
                self._set("is_confirming", False)

        def _refused(self, words):
            """"No" to an action that waits for consent. "Yes" isn't enough, so it only shows the question again."""
            if not (approval := self.brain.asking):
                return False
            said = wakeword.remainder(words)
            if said in ("no", "nope", "no thanks", "no thank you", "don t", "dont", "do not", "no don t", "no dont", "don t do that", "don t do it", "leave it",
                        "not now", "deny"):
                self.brain.reply(False, approval)
            elif said in ("yes", "yeah", "yep", "ok", "okay", "sure", "allow", "allow it", "do it", "go ahead", "yes please", "yes do it", "yes go ahead", "of course"):
                approval.was_announced = False
            else:
                return False
            self.settle(0)
            return True

        # Listening

        def _armed(self):
            """The key is being held. Show the orb powering up, then listen."""
            if self.state.phase == "asking" and self.asked:
                # A press meant for something else, just as the question appeared, doesn't count. Held as long as for talking, so neither does a slip.
                if time.monotonic() - self.asked.shown_at > 1 and self.asked.is_long:
                    self.open_window()
                elif time.monotonic() - self.asked.shown_at > 1:
                    self._set("is_confirming", True)
                    self.confirm_timer.start(int(max(1, settings.get("hold")) * 1000))
                return
            self.charge_timer.start(400)

        def _may_test(self):
            """Before the microphone test: one microphone at a time."""
            if self.is_listening or self.is_teaching or self.listener.is_finishing or self.speaker.is_speaking:
                return False
            self.charge_timer.stop()
            self.fire_timer.stop()
            self.listener.leave_standby()
            return True

        def _charge(self):
            microphonetest.now.stop()
            self._warm()
            if not self.state.visible:
                self.opened_by_charge = True
                self.show("idle", "")
            if self.is_silent or not self.speaker.is_speaking:
                self.listener.arm()  # after show(), which may close the microphone
            self.fire_timer.start(int(max(0.1, settings.get("hold") - 0.4) * 1000))

        def _released(self):
            self.charge_timer.stop()
            self.fire_timer.stop()
            if self.state.is_confirming:  # let go too early
                self._stop_confirming()
            elif self.is_listening:
                self.hands_free = True
                self._finish_when_quiet()
            elif self.opened_by_charge:  # let go too early
                self.opened_by_charge = False
                self.hide()
            else:
                self.update_standby()  # closes a microphone that was opened ahead

        def dictate(self, done):
            """The next words are for whoever asked, such as a new note, and not a request."""
            if self.is_listening or self.is_teaching or self.listener.is_finishing:
                return
            self.listen(hands_free=True)
            if self.is_listening:
                self.dictated = done

        def listen(self, hands_free):
            microphonetest.now.stop()
            self.opened_by_charge = False
            self.dictated = None
            self.quiet_timer.stop()
            self.is_teaching = False
            self.was_interrupted = self.speaker.is_speaking
            self.looking += 1
            self.brain.stop_touching()
            self._cut_short()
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

        def _cannot_hear(self, problem):
            self.quiet_timer.stop()
            self.is_listening = self.is_teaching = False
            self.dictated = None
            self.report(problem)

        def _hearing(self, words):
            if self.is_listening:
                self.state.caption = words
                self.state.changed.emit()
                if self.hands_free:
                    self._finish_when_quiet()

        def _woke(self, words, is_interrupting=False):
            """The name was heard while standing by. The listener keeps going, so the whole sentence counts."""
            if self.is_listening or self.is_teaching:
                return
            self.charge_timer.stop()
            self.fire_timer.stop()
            self.looking += 1
            self._cut_short()  # in silent mode an answer may still be on screen
            self._warm()
            self.was_called = True
            self.was_interrupted = is_interrupting
            self.is_listening = self.hands_free = True
            self.show("listening", words)
            self._finish_when_quiet()

        def _cut_short(self):
            """Ends what is being said, for good: without this, the reply would come back once it is complete."""
            job = self.brain.foreground
            if self.speaker.is_speaking and job:
                job.is_cut, job.cut = bool(job.streamed), job.answer
            self.speaker.stop()

        def _warm(self):
            """Gets the AI and the voice ready while the user is still talking."""
            self.brain.wake_approvals()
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
            caption, waited, quiet = self.state.caption, time.monotonic() - self.last_text, self.listener.quiet_for()
            needed = quick.wait(quick.ending(caption), settings.get("pause")) if caption else settings.get("endSilence")
            if caption and quiet < 3:  # words arrive late, so part of the wait may be over
                is_over = quiet >= needed and waited >= 0.3 and not self.listener.is_looking
            else:  # nothing was said, or too softly to notice: the words are all there is to go by, and they come in bursts
                is_over = waited >= (max(needed, 1.3) if caption else needed) and quiet >= needed
            if not is_over and waited < needed + 5:  # unless the room itself is noisy
                return self.quiet_timer.start(100)
            self.is_listening = False
            self.state.level = 0.0
            if caption:
                self.state.phase = "thinking"
                self.state.changed.emit()
            activity.began(quiet)
            self.listener.finish(self._heard)

        def _heard(self, words):
            if self.dictated:
                done, self.dictated, self.keep_talking = self.dictated, None, False
                if words:
                    done(words)
                if self.brain.foreground and not self.brain.approvals:
                    self.show("thinking", self.brain.foreground.prompt)
                else:
                    self.settle(0)
                return
            if self.was_called:
                words = wakeword.corrected(words)
            activity.reached("transcript")
            if words:
                self._used()
                if not wakeword.is_all(words):
                    helping.did("talk")
            if (wakeword.is_all(words) or not words and self.was_called and not self.was_interrupted) and not self.brain.asking and not self.is_silent:
                self._answer_call()
            elif not words:
                self.state.deep_next = False
                if self.brain.asking:
                    self.settle()
                elif not self.announcements and not self.rings and self.brain.foreground:
                    self.show("thinking", self.brain.foreground.prompt)
                else:
                    self.keep_talking = False
                    self.settle(0)
            elif wakeword.is_all(words):
                self.listen(hands_free=True)  # just the name: wait for the request
            elif self._silence(words) or self._privately(words) or self._halt(words) or self._refused(words) or self._take_back(words) or team.asked(self, words, is_offline) or self._skill(words) or self._moments(words) or self._connections(words) or self._look_back(words) or self._files(words) or self._quick(words) or self.front.asked(words):
                return
            elif self.was_called and self.was_interrupted and not wakeword.is_in(words):
                self.keep_talking = False
                self.settle(0)  # "Stop it, Tom" silences it, but was meant for someone else
            elif self.was_called and not wakeword.is_in(words) and len(wakeword.words(words).split()) <= 2 and not self.brain.asking and not self.is_silent:
                self._answer_call()  # it woke her, so it was the name, only spelled differently in the end
            elif self._touch(words) or self._look(words):
                return
            elif thinking.is_only_deep_dive(words):
                self.state.deep_next = True
                self.report("Deep dive it is. What should I look into?")
                self.keep_talking = not self.is_silent
            else:
                self.ask(words)

        def _answer_call(self):
            """Only the name was said, so she says that she is there, and then waits for the request."""
            self.last_answer = random.choice([one for one in answers(settings.get("userName").strip()) if one != self.last_answer])
            self.show("speaking", self.last_answer)
            self.keep_talking = True
            self.speaker.say(self.last_answer, is_kept=True)

        def typed(self, words):
            """Returns False if the request was turned down."""
            self.brain.wake_approvals()
            self.was_interrupted = self.speaker.is_speaking
            if wakeword.halt(words):
                self.speaker.stop()
            self._used()
            return (self._silence(words) or self._privately(words) or self._halt(words) or self._refused(words) or self._take_back(words) or team.asked(self, words, is_offline) or self._skill(words, typed=True) or self._moments(words) or self._connections(words, typed=True) or self._look_back(words, typed=True) or self._files(words, typed=True) or self._quick(words, typed=True)
                    or self.front.asked(words, typed=True) or self._touch(words, typed=True) or self._look(words, typed=True) or self.ask(words, typed=True))

        def _quick(self, words, typed=False):
            """A simple command that needs no AI. If any part of it doesn't work out before something is done, the AI gets it."""
            commands, outcomes = quick.commands_in(words), []
            if not commands:
                return False
            for command in commands:
                outcome = quick.run(command, self.timers)
                if not outcome:
                    if not outcomes:
                        return False
                    outcomes.append(("I could only do part of that.", True))
                    break
                outcomes.append(outcome)
            self._fall_silent()
            if any(command[0] == "timer" for command in commands):
                helping.did("timer")
            if len(commands) > 1:
                self._offer_skill(words)
            is_spoken = any(spoken for _, spoken in outcomes)
            said = [caption for caption, spoken in outcomes if spoken or not is_spoken][-1]
            activity.reached("done", is_end=not is_spoken)
            self._add(Entry(True, words), Entry(False, said if is_spoken else said + "."))
            activity.add(words, "Answered without the AI" if is_spoken else "Did it without the AI", said, group=uuid.uuid4().hex)
            self.brain.tell(f"Meanwhile the app itself handled “{words}”: {'it gave a summary of ' + commands[-1][1] if commands[-1][0] == 'summary' else said}")
            # The microphone would take a song for a request.
            kinds = {command[0] for command in commands}
            has_sound = bool(kinds & {"play", "next", "previous"}) or "pause" not in kinds and quick.is_playing()
            self.keep_talking = self._goes_on(typed) and not has_sound
            if is_spoken:
                self.show("speaking", said)
                self.speaker.say(said)
                return True
            self.show("idle", said)

            def leave():
                if self.state.phase != "idle" or self.state.caption != said:
                    return
                if self.brain.foreground and not self.brain.asking:
                    self.show("thinking", self.brain.foreground.prompt)
                else:
                    self.settle(0)
            QTimer.singleShot(1200, leave)
            return True

        def _touch(self, words, typed=False):
            """"Press Send in this window". If it names one thing there, no AI is needed; otherwise the AI gets the window and asks for each step."""
            deed = touch.wish(words)
            if not deed and not touch.is_asked(words):
                return False
            self._fall_silent()
            wanted = self.looking
            self.show("thinking", words, replacing=typed)

            def came(outcome):
                said = touch.words(outcome)
                self._add(Entry(False, said))
                self.brain.tell(f"Meanwhile the app itself handled “{words}”: {'done' if outcome == touch.DONE else 'it didn’t work, or the user didn’t allow it'}")
                if self.is_listening or self.speaker.is_speaking or self.brain.foreground or self.state.phase == "asking":
                    if outcome not in (touch.DONE, touch.REFUSED):
                        self.announcements.append(said)
                elif outcome == touch.REFUSED:
                    self.settle(0)
                elif outcome != touch.DONE:
                    self.report(said)
                else:
                    self.keep_talking = self._goes_on(typed)
                    self.show("idle", "Done")
                    self.settle(1200)

            def seen(window, problem):
                if self.looking != wanted:
                    return  # stopped, or something else was asked
                if not window:
                    return self._refuse_to_look(words, (problem or "I can't see an open window for that.").replace("I don't look at", "I don't touch"))
                if deed and (item := touch.find(deed, window.items)):
                    self._add(Entry(True, words))
                    return self.brain.touch(deed, item, window, words, came)
                # Nothing to go by, such as a page that a browser keeps to itself. Then the AI tries it its own way, as for any app.
                if not any(item.is_web for item in window.items) and (elements.is_browser(window.app) or not window.items):
                    return self.ask(words, typed)
                activity.add(words, "Read a window", window.app)
                window.may_touch = True
                self.ask(words, typed, (window, window.app, window.text))
            elements.read_soon(seen, self.post)
            return True

        def _look(self, words, typed=False, is_sure=False):
            """"Look at this": sends one picture of the front window along with the request."""
            if not (is_sure or look.is_asked(words)):
                return False
            self._fall_silent()
            wanted = self.looking
            self.show("thinking", words, replacing=typed)

            def taken(picture, app):
                if self.looking != wanted:
                    return  # stopped, or something else was asked
                if picture is None:
                    return self._refuse_to_look(words, app)
                activity.add(words, "Looked at a window", app)
                if self.brain.provider_for(words) in ai.SEES_PICTURES and health.ready <= ai.SEES_PICTURES:
                    return self.ask(words, typed, (picture, app, None))

                def read():
                    text = look.text(picture)
                    self.post(lambda: self.looking == wanted and self.ask(words, typed, (picture, app, text)))
                threading.Thread(target=read, daemon=True).start()

            def shoot():
                try:
                    look.take(self.own_windows(), taken)
                except OSError as problem:
                    activity.error("a window was not looked at", f"Looking at a window: {problem}")
                    taken(None, "I couldn't look at that window.")

            def seen(window, problem):
                if self.looking != wanted:
                    return
                if problem:
                    return self._refuse_to_look(words, problem)
                if not window or not window.is_enough or elements.is_about_looks(words):  # for the looks, only whether it may be seen
                    return shoot()
                activity.add(words, "Read a window", window.app)
                self.ask(words, typed, (window, window.app, window.text))
            elements.read_soon(seen, self.post)
            return True

        def own_windows(self):
            """Those that must not be in a picture."""
            mark.hide()
            return [int(w.winId()) for w in (self.window, self.orb_popup, self.pane, self.button) if w.isVisible()]

        def _refuse_to_look(self, words, reason):
            self.state.deep_next = False
            self._add(Entry(True, words), Entry(False, reason))
            self.report(reason)
            return True

        def _ring(self, timer):
            if moments.decide("timer", set()) != "say":
                return
            for i in range(3):
                QTimer.singleShot(i * 1000, qt.beep)
            news = f"Your {timer} is up."
            self._add(Entry(False, news))
            if self.state.phase == "asking" and not self.is_silent and not self.speaker.is_speaking:
                return self.speaker.say(news)  # the question stays on screen
            self.rings.append(news)
            # While words are still being recognised or worked on, it waits for a gap.
            if not (self.is_listening or self.is_teaching or self.speaker.is_speaking or self.brain.foreground or self.state.phase == "thinking"):
                self.settle()

        def _halt(self, words):
            """Handles "stop", "never mind" and "cancel…". Background work only ends if the user clearly means it."""
            halt = wakeword.halt(words)
            if not halt:
                return False
            self.question = None
            job, (kind, which) = self.brain.foreground, halt
            # While it is talking, just "stop" is about the talking. Work in the background goes on, and the user is told.
            is_hush = (kind == "everything" and self.was_interrupted and not self.brain.asking
                       and not re.search(r"\b(everything|all|abort|kill)\b", words, re.I))
            if kind == "everything" and not is_hush:
                self.stop_everything()
                return True
            if kind == "cancel" and which:
                if quick.commands_in(words):
                    return False  # the timer or the music, not a task about timers
                jobs = [*self.brain.background, *filter(None, [self.brain.foreground])]
                job = next((j for j in reversed(jobs) if set(which.split()) <= set(wakeword.words(j.prompt).split())), None)
                if not job:
                    return False  # "cancel my meeting" is for the AI
            elif kind == "cancel" and not job and not self.was_interrupted and self.brain.background:
                job = self.brain.background[-1]
            self.looking += 1
            self.keep_talking = self.state.deep_next = False
            if job:
                was_in_background = job.is_background
                self.brain.cancel(job)
                if was_in_background:
                    self.report(f"Okay, I've cancelled this one: {job.prompt}")
                    return True
            if not job and self.state.phase == "asking":
                self.answer(False)
            self.announcements.clear()  # "stop" means quiet; they are in the conversation
            if is_hush and self.brain.background:
                self.show("idle", f"Still working on: {self.brain.background[-1].prompt}\nSay “stop everything” to end that too.")
                self.settle()
            else:
                self.settle(0)
            return True

        def update_standby(self):
            """Listens for the name whenever the assistant is not listening already."""
            if not (settings.get("wakeWord") and settings.get("onboarded")) or self.is_listening or self.is_teaching or microphonetest.now.is_on:
                return self.listener.leave_standby()
            is_talking = not self.is_silent and (self.speaker.is_speaking or self.state.phase == "speaking")
            if is_talking and not settings.get("interrupt"):
                self.listener.leave_standby()
            else:
                self.listener.stand_by(is_interrupting=is_talking)

        def teach_name(self):
            """Learns how the recogniser spells the name in this user's voice."""
            if self.is_listening or self.is_teaching or self.speaker.is_speaking:
                return
            microphonetest.now.stop()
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
            self.looking += 1
            self.brain.stop_touching()
            self.dictated = self.state.timeline = None
            self.state.hits = ()
            self._cut_short()
            if self.is_listening or self.is_teaching:
                self.is_listening = self.is_teaching = False
                self.listener.stop()
            self.keep_talking = False

        def ask(self, words, typed=False, picture=None, advice=None, read=None):
            """Returns False if the request was turned down."""
            self._fall_silent()
            self.front.found = None
            if self.brain.is_full:
                return self._refuse(words, typed, settings.mode()["refusal"])
            if ai.needs_internet(self.brain.provider_for(words, read)) and is_offline() and not self.brain.can_stay_here():
                return self._refuse(words, typed, "I can't reach the internet right now.")
            if not self.is_silent:
                self.speaker.warm()
            if talks.is_old() and not (self.brain.foreground or any(not job.is_skill for job in self.brain.background) or self.brain.asking):
                self._clear_log()  # the old conversation stays in the list
            log = list(self.state.log)
            is_private = any(entry.is_private for entry in self.state.log)
            self._add(Entry(True, words, ai=ai.company(self.brain.provider_for(words, read))))
            deep = self.state.deep_next or thinking.asks_for_deep_dive(words)
            self.state.deep_next, self.state.is_deep = False, deep
            self.show("thinking", words, replacing=typed)  # spoken words are already on screen
            job = self.brain.ask(words, lambda provider: talks.handover(log, provider), lambda *event: self._handle(*event, typed=typed), deep, is_private, picture, advice,
                                 summary.data(when) if not (advice or picture or read) and (when := summary.wanted(words)) else None, read)
            job.is_about_outside = bool(read) or job.is_about_outside
            if not (advice or picture or read):
                self._offer_skill(words)
            job.screen, job.talk = talks.screen, talks.current if privacy.keeps_talks() else None
            self._step_aside(job, 15000)
            return True

        def _refuse(self, words, typed, reason):
            if not typed:  # typed words stay in the text box
                self._add(Entry(True, words), Entry(False, reason))
            self.report(reason)
            return False

        def _add(self, *entries):
            self.state.log += entries
            talks.keep(self.state.log)
            self.state.changed.emit()

        def _note(self, words, job):
            """Adds an answer. Another conversation may be on screen by the time it arrives."""
            entry = Entry(False, words, job.has_read_private, is_secret=job.has_read_secret, is_outside=job.is_about_outside or job.saw_window, ai=job.link and job.link.company)
            if job.screen == talks.screen or job.talk == talks.current:
                if job.talk != talks.current:
                    talks.leave_out(entry)  # its question was deleted, or never saved
                self._add(entry)
            elif job.talk:
                talks.add(entry, job.talk)

        def _handle(self, job, kind, value, typed):
            is_busy = self.is_listening or self.listener.is_finishing
            if kind == "done" and not value:
                helping.did("ask")
            if kind == "delta":
                activity.reached("AI")
                job.streamed += value
                if not (job.is_background or is_busy or job.is_cut):
                    self._speak(job, typed)
            elif kind == "text":
                if job.is_cut:
                    job.is_cut, job.cut = False, value
                    if any(c.isalpha() for c in value):
                        self._note(value, job)
                elif value and not job.is_background:  # only a background job's final answer matters
                    job.streamed = job.streamed or value
                    self._note(value, job)
                    if is_busy:
                        unsaid = memory.visible(job.streamed, is_complete=True)[job.spoken:]
                        if any(c.isalpha() for c in unsaid):
                            self.announcements.append(unsaid)
                    else:
                        self._speak(job, typed, is_complete=True)
                job.streamed, job.spoken = "", 0
            elif kind == "tool":
                # Only long work shows its steps.
                if not (job.is_background or self.is_listening or self.speaker.is_speaking or self.brain.asking) and time.monotonic() - job.started > 8:
                    self.show("thinking", value)
            elif kind == "trouble":
                pass
            elif kind == "ask":
                if self.state.phase != "asking" and (job is self.brain.foreground or self.state.phase == "idle"):
                    self.ask_for_consent()
            elif job.is_background and not value and job.answer and job.answer == job.cut:
                return  # it was said, up to where the user talked over it
            elif job.is_background and job.is_quiet and not (job.answer or value):
                self._note(f"Done: {job.prompt}", job)
            elif job.is_background:
                answer = value or job.answer or f"I've finished: {job.prompt}"
                self._note(answer, job)
                self.announcements.append(answer)
                if not (self.is_listening or self.is_teaching or self.speaker.is_speaking or self.brain.foreground):
                    self.settle()
                    self.keep_talking = job.is_resumed and self._goes_on(typed)  # it may have asked something
            elif value:
                if said := memory.visible(job.streamed).strip():  # it stopped halfway
                    self._note(said, job)
                self._note(value, job)
                self.announcements.append(value) if self.is_listening else self.report(value)
            elif not (self.is_listening or self.speaker.is_speaking) and any(a.is_about_note and a.job is job for a in self.brain.approvals):
                # Without the voice, the answer needs a moment to be read before the question takes its place.
                QTimer.singleShot(int(min(12, 2 + len(job.answer) / 18) * 1000) if job.answer else 0, self._ask_about_note)
            elif job.is_quiet and not job.answer:  # a simple command: doing it was the answer
                activity.reached("done", is_end=True)
                self._note("Done.", job)
                if not self.is_listening:
                    self.keep_talking = self._goes_on(typed)
                    self.show("idle", "Done")
                    self.settle(1200)
            elif not job.answer and not self.is_listening:
                self._note("Got it.", job)  # it only saved a note
                self.report("Got it.")
            elif not (self.is_listening or self.speaker.is_speaking):
                self.settle()

        def _ask_about_note(self):
            if not (self.brain.foreground or self.is_listening or self.speaker.is_speaking or self.state.phase == "asking"):
                self.settle(0)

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
                if self.is_listening or self.speaker.is_speaking or self.state.phase == "asking":
                    return self._step_aside(job, 2000)
                self.brain.move_to_background()
                self.keep_talking = False
                self.show("idle", "I'll carry on in the background.")
                self.settle()
            QTimer.singleShot(delay, check)

        def _spoken(self):
            if self.state.phase == "asking" or self.ask_for_consent():
                self.update_standby()
            elif self.speaker.is_answering:
                self.keep_talking = False
                self.listen(hands_free=True)
            elif self.brain.foreground:
                self._set("phase", "thinking")
                self.update_standby()
            else:
                self.settle()

        def tell(self, news, is_logged=True):
            """News that nobody asked for. It waits until nothing else is being said."""
            if is_logged:
                self._add(Entry(False, news))
            self.aloud.pop(news, None)
            self.announcements.append(news)
            if not (self.is_listening or self.is_teaching or self.speaker.is_speaking or self.brain.foreground):
                self.settle()

        # By itself

        def remark(self, one, is_again=False):
            """What nobody asked for, old and new: moments decides whether it is said now, only shown, kept for later or left out."""
            now = moments.look()
            verdict = moments.decide(one.kind, now)
            if verdict == "no" and one.kind == "reminder" and not any(other.kind == "reminder" for other in self.state.held):
                summary.undo = None  # not wanted, so not after a restart either
            if verdict == "no" or one.text in [other.text for other in self.state.held] or one.text in self.announcements:
                return
            if not one.is_logged and not (verdict == "wait" and "private" in now):  # what waits for the end of a private session isn't part of it
                entry = Entry(False, one.text, is_secret=one.is_private, is_outside=one.is_private)
                if one.is_private:
                    talks.leave_out(entry)
                self._add(entry)
                one.is_logged = True
            if one.is_logged:
                moments.last = one, self.state.log[-1].id if self.state.log else None
            if verdict == "wait":
                self._set("held", self.state.held + [one])
                return
            if one.kind in moments.IDEAS:
                moments.said_at = time.monotonic()
            if verdict == "show":
                self.notify(one.kind)
            shown = one.aloud if "call" in now else one.text  # others may see the screen
            self.announcements.append(shown)
            if one.kind != "timer":  # that always rings
                self.aloud[shown] = "" if verdict == "show" else one.aloud
            if one.kind == "reminder":
                summary.undo = None
            if not (self.is_listening or self.is_teaching or self.speaker.is_speaking or self.brain.foreground):
                self.settle()

        def _try_again(self):
            """With what waits. Windows doesn't report the end of a call, so while something waits, this looks every five seconds."""
            if not self.state.held or time.monotonic() - self.tried_at < 5:
                return
            self.tried_at, now = time.monotonic(), moments.look()
            ready = [one for one in self.state.held if one.until <= datetime.now() or moments.decide(one.kind, now) != "wait"]
            if ready:
                self._set("held", [one for one in self.state.held if one not in ready])
            for one in ready:
                if one.until > datetime.now():
                    self.remark(one)

        def chose(self, choice, one):
            """About something that waits: "seen", "not now" or "stop"."""
            self._set("held", [other for other in self.state.held if (other is not one if choice == "seen" else other.kind != one.kind)])
            if not any(other.kind == "reminder" for other in self.state.held):
                summary.undo = None
            if choice == "not now":
                moments.not_now(one.kind)
            elif choice == "stop":
                moments.turn(one.kind, False)

        def _voice_failed(self):
            self.has_voice_failed = True
            activity.error("the voice failed", "The voice stopped before it was done.")

        def open_help(self, part):
            """The tour or the check-up, on the left of the window."""
            if part == "tour":
                settings.put("tourOpen", True)
                helping.close()
            else:
                helping.start(self.post, self.has_voice_failed, is_offline())
            if self.window.stage:
                self.window.chat_button.setChecked(True)

        def _moments(self, words):
            """"Set quiet hours from 10 pm to 7 am", and right after a remark "why do you tell me this?", "not now" or "don't tell me that again"."""
            if part := helping.wish(words):
                self.open_help(part)
                self.open_window()
                return self._reply(words, helping.reply(part))
            last = moments.last[0] if moments.last and self.state.log and moments.last[1] == self.state.log[-1].id else None
            wish = moments.wish(words, is_after=last is not None)
            if not wish:
                return False
            if wish == ("why",):
                self._reply(words, moments.why(last.kind))
                moments.last = last, self.state.log[-1].id  # "then don't tell me that again"
                return True
            if wish in (("not now",), ("stop",)):
                if not moments.can_stop(last.kind):
                    return wish == ("stop",) and self._reply(words, moments.why(last.kind))
                self.chose(wish[0], last)
                return self._reply(words, "All right, I won't. You can switch it on again in the settings." if wish == ("stop",) else "All right, no more reminders today." if last.kind == "reminder" else "All right, not today.")
            if wish == ("brief",):
                return self._brief(words)
            answer = moments.reply(wish)
            return bool(answer) and self._reply(words, answer)

        def _used(self):
            """The first use of a day, once what the user said has been dealt with."""
            QTimer.singleShot(0, lambda: briefing.is_wanted() and self._brief(None))
            self.calendar.used()

        def _brief(self, words):
            """"Brief me", or by itself without words."""
            now = datetime.now()
            today = datetime.combine(now.date(), datetime.min.time()).timestamp()
            settings.put("briefedOn", moments.day(now))
            if words:
                self._fall_silent()
                self.show("thinking", words)
            turn, tasks, waiting = self.looking, self._open_tasks(), len(self.brain.approvals)
            talk = resume.last([one for one in talks.everything if today - 7 * 86400 < one.updated < today])
            left = resume.text(talk and resume.topic(talk), False, None, tasks, waiting) if talk or tasks or waiting else ""
            due = summary.due("soon") if settings.get("remember") else ""
            planned = briefing.planned(now)

            def done(events, why, mail):
                if words and self.looking != turn:
                    return  # stopped, or something else was asked
                text, aloud = briefing.of(now, settings.get("userName").strip(), events, why, due if due.startswith("Due") else "", planned, mail, left)
                if events is not None or mail is not None:
                    activity.add(words or "The briefing of the day", "Counted your unread email" if events is None else "Looked in your calendar", "", level=3)
                if words:
                    self._replied(words, timeline.Reply(text, is_private=True, is_outside=True), typed=True)
                else:
                    self.remark(Remark("briefing", text, aloud, now + timedelta(hours=2), is_private=True))
            briefing.gather(now, bool(words), done, self.post)
            return True

        def report(self, problem):
            self.keep_talking = False
            self.show("speaking", problem)
            self.speaker.say(problem)

        def settle(self, delay=4000):
            """Nothing left to say: give any waiting news, listen for a reply, or leave."""
            if self.ask_for_consent():
                return
            if self.rings or self.announcements:
                news = (self.rings or self.announcements).pop(0)
                own = self.aloud.pop(news, None)
                said, shown = news if own is None else own, news
                if own and moments.is_blocked():  # a remark that waited for its turn, and that may have come in a call
                    said, shown = "", own if "call" in moments.look() else news
                self.show("speaking", shown)
                return self.speaker.say(said or news, is_aloud=bool(said))
            if self.keep_talking:  # the conversation ends when the user stays quiet
                self.keep_talking = False
                return self.listen(hands_free=True)
            self._set("phase", "idle")
            self.hide_timer.start(delay)  # time to finish reading
            self.update_standby()

        def show(self, phase, caption, replacing=True):
            self.hide_timer.stop()
            self.close_timer.stop()
            if phase != "asking":
                self.confirm_timer.stop()
                self.state.is_confirming = False
            self.state.phase = phase
            if phase == "asking":
                self.window.end_find()
            if replacing and caption != self.state.caption:
                self.state.caption_id += 1
            self.state.caption = caption
            self.state.visible = True
            if not self.window.isActiveWindow() and not self.popup.isVisible():
                self.popup.present()
            self.state.changed.emit()
            self.update_standby()

        def hide(self, at_once=False):
            if not at_once and self.state.visible and self.popup.is_busy:  # being moved or read
                return self.settle(1500)
            self.state.visible, self.state.phase = False, "idle"
            self.state.changed.emit()
            self.hide_timer.stop()
            self.close_timer.start(800)
            self.update_standby()

        def _stop_pressed(self):
            had_tasks = bool(self.brain.background)  # then it says what it stopped
            self.stop_everything()
            if not had_tasks:
                self.show("idle", "Stopped.")
                self.settle(3000)

        def stop_everything(self):
            """Also ends work in the background, and says so."""
            helping.did("stop")
            tasks = list(self.brain.background)
            self.is_stopping = True
            self.brain.decline_notes()
            for job in tasks:
                self.brain.cancel(job)
            connections.stop()
            self.stop()
            if tasks:
                self.show("idle", f"Stopped. That includes: {tasks[0].prompt}" if len(tasks) == 1 else
                          f"Stopped everything, including {len(tasks)} tasks in the background.")
                self.settle(3000)

        def stop(self):
            """Stops what is on screen. Background tasks carry on; the menu, "stop" or the main window end those."""
            for timer in (self.charge_timer, self.fire_timer, self.quiet_timer):
                timer.stop()
            self.is_listening = self.is_teaching = self.keep_talking = self.state.deep_next = False
            self.question = self.dictated = None
            self.looking += 1
            self.announcements.clear()
            self.listener.stop()
            self.is_stopping = True
            self._stop_confirming()
            if self.state.phase == "asking":
                self.answer(False)
            for job in filter(None, (self.brain.foreground, self.front.rewriting)):
                self.brain.cancel(job)
            self.speaker.stop()
            self.hide(at_once=True)
            self.is_stopping = False
            if not self.ask_for_consent() and self.rings:  # work in the background may still need an answer
                self.settle()

        def new_conversation(self):
            self.brain.decline_notes()
            self.stop()
            self._clear_log()
            if self.state.phase != "asking":  # work in the background may need an answer
                self._set("caption", "")

        def _clear_log(self):
            self.brain.new_conversation()
            talks.start_new()
            self.state.log = []

        def open_talk(self, talk, first=None):
            """Goes on with a saved conversation. The AI gets its last messages along with the next request. With first, talk is a new branch of that one."""
            if talk.id == talks.current:
                return talks.touch()
            self._cut_short()
            self.brain.move_to_background()  # what it was doing may finish, and an action that waits for consent goes on waiting
            if self.state.phase == "asking":
                self.state.phase = "idle"
            marks = self.brain.marks() if first and first.id == talks.current else None
            self._clear_log()
            if first:
                talks.branch(talk)
                self.brain.branched(first.entries, marks)
            else:
                talks.open(talk)
                self.brain.reopened(talk.entries)
            self.state.log, self.state.caption = list(talk.entries), ""
            self.stop()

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
    log.add("opened")
    server.newConnection.connect(lambda: (server.nextPendingConnection().close(), app.open_window()))
    qt.aboutToQuit.connect(lambda: (app.quit(), settings.flush(), files.finish(), diary.clean_up(), log.add("closed")))
    diary.clean_up()  # after a crash
    if "--ask" in sys.argv[:-1]:
        app.start_listening()
        app.ask(sys.argv[sys.argv.index("--ask") + 1], typed="--typed" in sys.argv)
    else:
        if settings.get("onboarded"):
            app.start_listening()
        if "--login" not in sys.argv or not settings.get("onboarded"):  # started by Windows, it waits quietly by the clock
            app.open_window()
    qt.exec()


if __name__ == "__main__":
    if "--self-check" in sys.argv:
        self_check()
        shared = Path(__file__).parents[1] / "tests"  # only in a checkout
        if shared.exists():
            phrase_check(shared / "phrases.json")
            memory.check_shared(shared / "recall.json")
            forge.check_shared(shared / "skills.json")
            moments.check_shared(shared / "presence.json")
            briefing.check_shared(shared / "presence.json")
            ahead.check_shared(shared / "presence.json")
            takeback.check_shared(shared / "chronos.json")
            timeline.check_shared(shared / "chronos.json")
            summary.check_shared(shared / "chronos.json")
            resume.check_shared(shared / "chronos.json")
            places.check_shared(shared / "chronos.json")
            workspaces.check_shared(shared / "chronos.json")
            reading.check_shared(shared / "vision.json")
            elements.check_shared(shared / "vision.json")
            touch.check_shared(shared / "vision.json")
            reader.check_shared(shared / "vision.json")
            find.check_shared(shared / "vision.json")
            connections.check_shared(shared)
            use.check_shared(shared / "connect.json")
            extensions.check_shared(shared / "connect.json")
            pronunciation.check_shared(shared / "presence.json")
            manner.check_shared(shared / "presence.json")
            branch.check_shared(shared / "presence.json")
            liking.check_shared(shared / "evolution.json")
            import style
            style.check()
            for part in (overview, projects, wave):
                part.check_shared(shared / "interface.json")
            microphonetest.check_shared(shared / "interface.json")
            helping.check_shared(shared / "interface.json")
            suited.check_shared(shared / "interface.json")
            palette.check_shared(shared / "interface.json")
            reach.check_shared(shared / "interface.json")
            backup.check_shared(shared)
            team.check_shared(shared / "evolution.json")
            if sys.platform == "win32":  # its rules know only Windows paths
                for mode in settings.MODES:  # none of them may be less careful
                    settings._values["mode"] = mode
                    guard.check_shared(shared / "safety.json")
    elif "--check-extension" in sys.argv[:-1]:
        sys.exit(extensions.extension.try_out(sys.argv[sys.argv.index("--check-extension") + 1]))
    elif "--hear" in sys.argv[:-1]:
        hear(sys.argv[sys.argv.index("--hear") + 1])
    else:
        log.start(settings.folder)
        main()

"""Eris for Windows. Run with no arguments, or: --self-check, --ask "..." [--typed], --hear speech.wav"""
import sys, time
import settings, wakeword
from brain import Brain
from holdkey import HoldGesture, HoldKey

STOP_WORDS = {"stop", "cancel", "stop that", "cancel that", "never mind", "nevermind"}


def self_check():
    from provider import parse
    assert parse("claude", '{"type":"system","subtype":"init","session_id":"a"}') == [("session", "a")]
    assert parse("claude", '{"type":"assistant","message":{"content":[{"type":"text","text":"Hi"},'
                 '{"type":"tool_use","name":"Bash","input":{"description":"Open Edge"}}]}}') == [("text", "Hi"), ("tool", "Open Edge")]
    assert parse("claude", '{"type":"assistant","error":"x","message":{"content":[{"type":"text","text":"Not logged in"}]}}') == []
    assert parse("claude", '{"type":"result","is_error":false,"result":"Hi"}') == [("done", None)]
    assert parse("claude", '{"type":"result","is_error":true,"result":"boom"}') == [("done", "boom")]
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
    from PySide6.QtNetwork import QLocalServer, QLocalSocket
    from PySide6.QtWidgets import QApplication, QMenu, QSystemTrayIcon
    from pathlib import Path
    from listener import Listener
    from orb import PopUp
    from speaker import Speaker
    from window import MainWindow

    class State(QObject):
        """What the orb and the window show."""
        changed = Signal()
        phase, caption, caption_id, visible, level = "idle", "", 0, False, 0.0  # the orb reads level every frame

        def __init__(self):
            super().__init__()
            self.log = []  # (from the user?, text)
            self.tasks = []  # running in the background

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

            self.popup = PopUp(self.state, self.stop)
            self.window = MainWindow(self)
            self.key = HoldKey(self._armed, self._released)
            self.key_timer = QTimer(self.state, interval=70, timeout=self.key.poll)
            self.check_timer = QTimer(self.state, interval=3000, timeout=self.listener.check)

            self.tray = QSystemTrayIcon(qt.windowIcon(), self.state)
            self.menu = QMenu()
            self.menu.addAction("Open", self.open_window)
            self.menu.addAction("Hold Ctrl to talk").setEnabled(False)
            self.menu.addSeparator()
            self.menu.addAction("Stop", self.stop)
            self.menu.addAction("Quit", qt.quit)
            self.tray.setContextMenu(self.menu)
            self.tray.setToolTip(settings.name())
            self.tray.activated.connect(
                lambda reason: reason == QSystemTrayIcon.ActivationReason.Trigger and self.open_window())
            self.tray.show()

        # Starting up

        def start_listening(self):
            self.key_timer.start()
            self.check_timer.start()
            self.update_standby()

        def begin(self):
            """The first-launch questions have been answered."""
            settings.put("onboarded", True)
            self.window.rebuild()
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

        # Listening

        def _armed(self):
            """The key is being held. Show the orb powering up, then listen."""
            self.charge_timer.start(400)

        def _charge(self):
            if not self.state.visible:
                self.opened_by_charge = True
                self.show("idle", "")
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

        def listen(self, hands_free):
            self.opened_by_charge = False
            self.quiet_timer.stop()
            self.speaker.stop()
            self.is_listening, self.hands_free = True, hands_free
            self.show("listening", "")
            if problem := self.listener.start():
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
            self.is_listening = self.hands_free = True
            self.show("listening", words)
            self._finish_when_quiet()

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
            self.listener.finish(self._heard)

        def _heard(self, words):
            if not words:
                if not self.announcements and self.brain.foreground:
                    self.show("thinking", self.brain.foreground.prompt)
                else:
                    self.keep_talking = False
                    self.settle(0)
            elif wakeword.is_all(words):
                self.listen(hands_free=True)  # just the name: wait for the request
            elif wakeword.remainder(words) in STOP_WORDS and (self.brain.foreground or self.brain.background):
                self.brain.cancel(self.brain.foreground or self.brain.background[-1])
                self.report("Okay, I've stopped.")
            else:
                self.ask(words)

        def update_standby(self):
            """Listens for the name whenever the assistant is not listening or speaking already."""
            if (settings.get("wakeWord") and settings.get("onboarded")
                    and not (self.is_listening or self.is_teaching or self.speaker.is_speaking)):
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
                    settings.put("heardAs", [*settings.get("heardAs"), heard])
                self.show("idle", f"I heard “{words}”. I'll answer to that.")
            self.settle()

        # Answering

        def ask(self, words, typed=False):
            self.speaker.stop()
            if self.is_listening:  # typed while the microphone was open
                self.is_listening = False
                self.listener.stop()
            self.keep_talking = False
            if len(self.brain.background) + bool(self.brain.foreground) > 3:
                return self.report("I've already got four things on the go. Let me finish one first.")
            recent = "\n".join(f"{'User' if from_user else 'You'}: {said}" for from_user, said in self.state.log[-8:])
            self.state.log.append((True, words))
            self.show("thinking", words, replacing=typed)  # spoken words are already on screen
            job = self.brain.ask(words, recent, lambda *event: self._handle(*event, typed=typed))
            self._step_aside(job, 15000)

        def _handle(self, job, kind, value, typed):
            if kind == "text":
                if job.is_background:
                    return  # only its final answer matters
                self.state.log.append((False, value))
                if self.is_listening:
                    self.announcements.append(value)
                    return self.state.changed.emit()
                self.keep_talking = not typed and settings.get("keepListening")
                self.show("speaking", value)
                self.speaker.say(value)
            elif kind == "tool":
                if not (job.is_background or self.is_listening or self.speaker.is_speaking):
                    self.show("thinking", value)
            elif job.is_background:
                answer = value or job.answer or f"I've finished: {job.prompt}"
                self.state.log.append((False, answer))
                self.announcements.append(answer)
                self.state.changed.emit()
                if not (self.is_listening or self.is_teaching or self.speaker.is_speaking or self.brain.foreground):
                    self.settle()
            elif value:
                self.announcements.append(value) if self.is_listening else self.report(value)
            elif not (self.is_listening or self.speaker.is_speaking):
                self.settle()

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
            self.listener.leave_standby() if phase == "speaking" else self.update_standby()

        def hide(self):
            self.state.visible, self.state.phase = False, "idle"
            self.state.changed.emit()
            self.hide_timer.stop()
            self.close_timer.start(800)
            self.update_standby()

        def stop(self):
            """Stops what is on screen. Background tasks carry on; the main window can cancel those."""
            for timer in (self.charge_timer, self.fire_timer, self.quiet_timer):
                timer.stop()
            self.is_listening = self.is_teaching = self.keep_talking = False
            self.listener.stop()
            if self.brain.foreground:
                self.brain.cancel(self.brain.foreground)
            self.speaker.stop()
            self.hide()

        def new_conversation(self):
            self.stop()
            self.brain.new_conversation()
            self.state.log.clear()
            self.state.caption = ""
            self.state.changed.emit()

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
    qt.aboutToQuit.connect(app.brain.cancel_all)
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
            sys.stdout = sys.stderr = open(settings.folder / "eris.log", "w", buffering=1, encoding="utf-8")
        main()

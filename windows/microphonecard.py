"""The choice of microphone. The same as in Sources/Microphones.swift."""
from PySide6.QtCore import QTimer
from PySide6.QtWidgets import QProgressBar
import microphones, microphonetest, settings
from style import WARNING, Button, accent
from window import SMALL, Card, choose


class MicrophoneCard(Card):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.choice = Button("Microphone", self._open)
        self.row("Microphone", self.choice)
        self.hint = self.note("")
        self.test = Button("Test the microphone", self._test, "Test")
        self.row("Does it hear you?", self.test)
        self.bar = QProgressBar()
        self.bar.setAccessibleName("Loudness")
        self.bar.setTextVisible(False)
        self.bar.setFixedHeight(4)
        self.bar.hide()
        self.column.addWidget(self.bar)
        self.heard = self.note("Opens the microphone for ten seconds and shows how loud it is. Nothing is recorded.")
        self.timer = QTimer(self, singleShot=True, interval=microphonetest.SECONDS * 1000, timeout=microphonetest.now.stop)
        self.note("I listen for English only: the speech recognition I use on Windows knows no other language. You can type in others.")
        self._show()

    def _test(self):
        if microphonetest.now.is_on:
            return microphonetest.now.stop()
        microphonetest.now.start(self.app.post, self._loud)
        if microphonetest.now.is_on:
            self.bar.setStyleSheet("QProgressBar { background: rgba(255,255,255,0.09); border: none; border-radius: 2px; }"
                                   f"QProgressBar::chunk {{ background: {accent().name()}; border-radius: 2px; }}")
            self.timer.start()

    def _loud(self, level, said):
        try:
            is_on = microphonetest.now.is_on
            self.bar.setValue(round(level * 100))
            self.bar.setVisible(is_on)
            self.heard.setText(said)
            if self.test.words != (words := "Stop" if is_on else "Test"):
                self.test.change(words=words)
                self.test.setAccessibleName("Stop the microphone test" if is_on else "Test the microphone")
            if not is_on:
                self.timer.stop()
        except RuntimeError:
            pass  # the window changed meanwhile

    def hideEvent(self, event):  # another page, or the window is closed or minimised
        microphonetest.now.stop()

    def _all(self):
        import sounddevice as sd
        import audio
        try:
            audio.refresh()
            return microphones.everything()
        except (sd.PortAudioError, ValueError):
            return []

    def _show(self, among=None):
        name = settings.get("microphone")
        self.choice.change(words=f"{name[:24] or 'The one Windows uses'} ▾")
        self.choice.setAccessibleName(f"Microphone: {name or 'the one Windows uses'}")
        is_gone = bool(name) and among is not None and microphones.pick(name, among) is None
        self.hint.setText(f"“{name}” isn't connected. Until it is back, I use the microphone that Windows uses." if is_gone else "")
        self.hint.setStyleSheet(f"font-size: 11px; color: {WARNING.name()};" if is_gone else SMALL)
        self.hint.setVisible(is_gone)

    def showEvent(self, event):
        self._show(self._all() if settings.get("microphone") else None)

    def _open(self):
        among = self._all()

        def picked(name):
            settings.put("microphone", name)
            self._show(among)
            self.app.listener.reopen()
        choose(self.choice, [("", "The one Windows uses"), *((name, name) for _, name in among)], picked)

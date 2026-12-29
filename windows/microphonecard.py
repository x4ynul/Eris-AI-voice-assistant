"""The choice of microphone. The same as in Sources/Microphones.swift."""
import microphones, settings
from style import WARNING, Button
from window import SMALL, Card, choose


class MicrophoneCard(Card):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.choice = Button("Microphone", self._open)
        self.row("Microphone", self.choice)
        self.hint = self.note("")
        self.note("I listen for English only: the speech recognition I use on Windows knows no other language. You can type in others.")
        self._show()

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

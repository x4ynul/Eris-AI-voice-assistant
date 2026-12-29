"""The shortcut and the notifications, in the settings."""
import settings
from reach import CHOICES, PATIENCE
from style import WARNING, Button, Switch
from window import SMALL, Card, choose


class ReachCard(Card):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.choice = Button("Shortcut to find things", lambda: choose(self.choice, [("", "Off"), *((name, name) for name in CHOICES)], self._pick))
        self.row("Shortcut to find things", self.choice)
        self.hint = self.note("")
        self.row("Notifications", Switch("notify", "Notifications"))
        self.note(f"While this window is out of sight: for what I only show and don't say, and for a question that has waited for {PATIENCE} seconds. They never say what it is about, and there are "
                  "none in a private session. If none come, look in the notification settings of Windows.")
        self._show()

    def _pick(self, name):
        is_free = self.app.reach_key.use(name)
        if is_free:
            settings.put("reachKey", name)
        self._show("" if is_free else name)

    def _show(self, refused=""):
        key = settings.get("reachKey")
        self.choice.change(words=f"{key or 'Off'} ▾")
        self.choice.setAccessibleName(f"Shortcut to find things: {key or 'off'}")
        is_lost = bool(key) and self.app.reach_key.held != key
        self.hint.setText(f"{refused} is taken by another app, so nothing was changed. Try another one." if refused else
                          f"{key} is taken by another app now. Try another one." if is_lost else
                          f"{key} opens this window and its search from every app." if key else "Ctrl+K finds anything in this window. A shortcut here opens it from every app.")
        self.hint.setStyleSheet(f"font-size: 11px; color: {WARNING.name()};" if refused or is_lost else SMALL)

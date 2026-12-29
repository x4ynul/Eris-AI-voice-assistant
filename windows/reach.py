"""An optional shortcut that opens the search from every app, and notifications of Windows. Both are off until chosen. The same as Sources/Reach.swift."""
import json
from unittest import mock
import moments, privacy, settings
from holdkey import StopKey

CHOICES = {"Ctrl+Shift+K": (0x4006, 0x4B), "Ctrl+Alt+K": (0x4003, 0x4B), "Ctrl+Shift+Space": (0x4006, 0x20)}  # not again while it is held, and which keys with it


class ReachKey:
    def __init__(self, on_press):
        self._on_press, self._key, self.held = on_press, None, ""

    def register(self, keys):
        """Something with close(), or None if it is taken. Checks put their own here."""
        key = StopKey(self._on_press, *keys)
        return key if key.is_on else None

    def use(self, name):
        """Whether it works from now on. One that is taken changes nothing."""
        if name == self.held:
            return True
        new = None
        if name in CHOICES:
            new = self.register(CHOICES[name])
            if not new:
                return False
        if self._key:
            self._key.close()
        self._key, self.held = new, name if new else ""
        return True


PATIENCE = 20  # seconds. A question that was just asked is under the orb; only one that nobody answered needs more
# They say what kind of thing it is and never what it says, because Windows keeps them and shows them on a locked screen.
WORDS = {
    None: "I need your OK before I can go on. Click to see what it is about.",
    "timer": "A timer is up.",
    "reminder": "Something you noted has a date. Click to read it.",
    "schedule": "A skill that starts by itself has news. Click to read it.",
    "trouble": "Something didn't work. Click to read what.",
    "meeting": "Something in your calendar starts soon.",
    "briefing": "Your briefing is ready. Click to read it.",
    "habit": "I have a suggestion. Click to read it.",
    "routine": "I have a suggestion. Click to read it.",
}


def notice(kind, is_seen, is_on=None, is_private=None):
    """kind: of the remark, None for a question. None if there is to be no notification. is_seen: the window of Eris is in view."""
    is_on = settings.get("notify") if is_on is None else is_on
    is_private = privacy.is_on if is_private is None else is_private
    return WORDS[kind] if is_on and not is_seen and not is_private else None


def check():
    """Registers nothing: that is replaced."""
    log = []

    class Held:
        def __init__(self, keys):
            self.keys = keys
            log.append(("hold", keys))

        def close(self):
            log.append(("let go", self.keys))
    with mock.patch.object(ReachKey, "register", lambda self, keys: None if keys[1] == 0x20 else Held(keys)):
        key, (first, second, _) = ReachKey(None), CHOICES.values()
        assert key.use("Ctrl+Shift+K") and key.use("Ctrl+Shift+K") and key.held == "Ctrl+Shift+K"
        assert not key.use("Ctrl+Shift+Space") and key.held == "Ctrl+Shift+K"  # a taken one changes nothing
        assert key.use("Ctrl+Alt+K") and key.use("") and not key.held and key.use("nonsense")
        assert log == [("hold", first), ("hold", second), ("let go", first), ("let go", second)]
    assert set(WORDS) - {None} == set(moments.KINDS)


def check_shared(file):
    for one in json.loads(file.read_text("utf-8"))["reach"]["notices"]:
        assert notice(one["kind"], one["seen"], one["on"], one["private"]) == one["text"], one

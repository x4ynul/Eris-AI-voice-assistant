"""Watches the Ctrl keys in every app. It asks Windows whether one is down and whether anything else is,
never which key, so it cannot see what is typed."""
import sys

CONTROL, CONTROLS = 0x11, {0x11, 0xA2, 0xA3}


class HoldGesture:
    """Recognises one key held on its own. Typing or clicking meanwhile means it was meant for something else."""
    def __init__(self):
        self._was_down = self._armed = False

    def update(self, is_down, interrupted):
        was_down, self._was_down = self._was_down, is_down
        if self._armed and (not is_down or interrupted):
            self._armed = False
            return "release"
        if is_down and not was_down and not interrupted:
            self._armed = True
            return "arm"
        return None


class HoldKey:
    def __init__(self, on_arm, on_release):
        self._gesture = HoldGesture()
        self._actions = {"arm": on_arm, "release": on_release}

    def poll(self):
        """Call this about 15 times a second."""
        if sys.platform != "win32":
            return
        from ctypes import windll
        down = lambda key: bool(windll.user32.GetAsyncKeyState(key) & 0x8000)
        is_down = down(CONTROL)
        interrupted = is_down and any(down(key) for key in range(1, 0xFF) if key not in CONTROLS)  # mouse buttons too
        if action := self._gesture.update(is_down, interrupted):
            self._actions[action]()

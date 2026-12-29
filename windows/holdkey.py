"""Watches the Ctrl keys in every app. It asks Windows whether one is down and whether anything else is,
never which key, so it cannot see what is typed."""
import sys, threading
import log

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


class StopKey:
    """Ctrl+Alt+Esc stops everything, in whichever app the user is. Windows reports only this combination. Other ones: see reach.py."""
    def __init__(self, on_press, flags=0x4003, code=0x1B):  # not again while it is held, Ctrl, Alt; Esc
        self.is_on, self.thread_id = False, None
        if sys.platform != "win32":
            return
        ready = threading.Event()
        threading.Thread(target=self._wait, args=(on_press, ready, flags, code), daemon=True).start()
        ready.wait(2)

    def close(self):
        if self.is_on:
            from ctypes import windll
            windll.user32.PostThreadMessageW(self.thread_id, 0x0012, 0, 0)  # WM_QUIT

    def _wait(self, on_press, ready, flags, code):
        import ctypes
        from ctypes import byref, windll, wintypes
        self.thread_id = windll.kernel32.GetCurrentThreadId()
        self.is_on = bool(windll.user32.RegisterHotKey(None, 1, flags, code))
        message = wintypes.MSG()
        windll.user32.PeekMessageW(byref(message), None, 0, 0, 0)  # from now on it can get messages
        ready.set()
        if not self.is_on:
            return log.add("a shortcut is taken")
        while windll.user32.GetMessageW(byref(message), None, 0, 0) > 0:
            if message.message == 0x0312:  # WM_HOTKEY
                on_press()
        windll.user32.UnregisterHotKey(None, 1)


def check():
    """On a real Windows PC. Presses nothing: the message comes from here."""
    if sys.platform != "win32":
        return
    from ctypes import windll
    pressed = threading.Event()
    key = StopKey(pressed.set)
    if key.is_on:  # another Eris may be running
        windll.user32.PostThreadMessageW(key.thread_id, 0x0312, 1, 0)
        assert pressed.wait(3)
        key.close()

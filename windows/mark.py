"""A frame around something on the screen, for a few seconds. It lets every click through and never takes the focus."""
import sys
from PySide6.QtCore import QRectF, Qt, QTimer
from PySide6.QtGui import QPen
from PySide6.QtWidgets import QWidget
from orb import phase_color
from silent import FLAGS
from style import faded, painter_for

EDGE = 7
_shown = None


class Mark(QWidget):
    def __init__(self, box):
        super().__init__(None, FLAGS | Qt.WindowType.WindowTransparentForInput)
        for one in (Qt.WidgetAttribute.WA_TranslucentBackground, Qt.WidgetAttribute.WA_ShowWithoutActivating, Qt.WidgetAttribute.WA_TransparentForMouseEvents):
            self.setAttribute(one)
        self.place = box[0] - EDGE, box[1] - EDGE, box[2] - box[0] + 2 * EDGE, box[3] - box[1] + 2 * EDGE
        self._hooks, self._heard = [], None
        QTimer.singleShot(4000, self, self.leave)

    def paintEvent(self, _):
        painter = painter_for(self)
        for width, color in ((5, faded(phase_color("idle"), 0.35)), (3, phase_color("idle"))):
            painter.setPen(QPen(color, width))
            painter.drawRoundedRect(QRectF(self.rect()).adjusted(3, 3, -3, -3), 7, 7)

    def present(self, window):
        if sys.platform != "win32":
            self.setGeometry(*self.place)
            return self.show()
        import ctypes, win
        from ctypes import wintypes
        x, y, w, h = self.place  # real pixels, which Qt would count in its own way
        self.show()
        win.user32.SetWindowPos(wintypes.HWND(int(self.winId())), wintypes.HWND(-1), x, y, w, h, 0x10)  # HWND_TOPMOST; NOACTIVATE

        def heard(hook, event, moved, thing, child, thread, time):  # Windows says when the window moves, scrolls or another one comes up
            if event == 3 or moved == window and not thing or event == 0x12:
                QTimer.singleShot(0, self.leave)
        self._heard = ctypes.WINFUNCTYPE(None, wintypes.HANDLE, wintypes.DWORD, wintypes.HWND, ctypes.c_long, ctypes.c_long, wintypes.DWORD, wintypes.DWORD)(heard)
        win.user32.SetWinEventHook.restype = wintypes.HANDLE
        for first, last, process in ((3, 3, 0), (0x12, 0x12, win.process_of(window)), (0x800B, 0x800B, win.process_of(window))):  # FOREGROUND, SCROLLINGSTART, LOCATIONCHANGE
            self._hooks.append(win.user32.SetWinEventHook(first, last, None, self._heard, process, 0, 0))

    def leave(self):
        global _shown
        for hook in self._hooks:
            import win
            from ctypes import wintypes
            win.user32.UnhookWinEvent(wintypes.HANDLE(hook))
        self._hooks = []
        if _shown is self:
            _shown = None
        self.hide()
        self.deleteLater()


def hide():
    if _shown:
        _shown.leave()


def show(box, window):
    global _shown
    hide()
    _shown = Mark(box)
    _shown.present(window)

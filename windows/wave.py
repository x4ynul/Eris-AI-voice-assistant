"""How loud it was in the last moments, as small bars below the orb while it listens. The numbers are the same as in Sources/Wave.swift."""
import json, math
from pathlib import Path
from PySide6.QtCore import QRectF, Qt, QTimer
from PySide6.QtGui import QColor, QPainter
from PySide6.QtWidgets import QWidget
import settings

COUNT, TALLEST, LEAST = 25, 18.0, 2.0


def height(level):
    return LEAST + (TALLEST - LEAST) * math.sqrt(min(1, max(0, level))) if math.isfinite(level) else LEAST


def is_shown(phase, visible, less_motion):
    """Only while the user speaks, somebody can see it and the system isn't asked for less motion."""
    return phase == "listening" and bool(visible) and not less_motion


class Wave(QWidget):
    """It takes the level that the microphone gives the orb anyway, and its clock runs only while it is seen."""
    def __init__(self, state, color):
        super().__init__()
        self.state, self._color, self.heights = state, color, [LEAST] * COUNT
        self.setFixedHeight(int(TALLEST))
        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self._timer = QTimer(self, timeout=self._tick)

    def showEvent(self, event):
        self.heights = [LEAST] * COUNT
        self._timer.start(100 if settings.get("mode") == "eco" else 50)

    def hideEvent(self, event):
        self._timer.stop()

    def _tick(self):
        self.heights = [*self.heights[1:], height(self.state.level)]  # the latest is on the right
        self.update()

    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.setPen(Qt.PenStyle.NoPen)
        for i, tall in enumerate(self.heights):
            color = QColor(self._color(self.state.phase))
            color.setAlphaF(0.75 * min(1, (min(i, COUNT - 1 - i) + 1) / 6))
            painter.setBrush(color)
            painter.drawRoundedRect(QRectF(self.width() / 2 + (i - (COUNT - 1) / 2) * 5 - 1, (self.height() - tall) / 2, 2, tall), 1, 1)


def check():
    assert height(math.nan) == LEAST and is_shown("listening", True, False)
    assert not any((is_shown("listening", False, False), is_shown("listening", True, True), is_shown("speaking", True, False), is_shown("idle", True, False)))


def check_shared(file):
    for level, expected in json.loads(Path(file).read_text(encoding="utf-8"))["overview"]["wave"]:
        assert abs(height(level) - expected) < 0.01, (level, height(level))

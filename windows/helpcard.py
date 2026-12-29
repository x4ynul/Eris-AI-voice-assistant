"""Above the conversation: the check-up while it is open, otherwise the tour until it is left. The same as in Sources/Helping.swift."""
import os, sys
from PySide6.QtCore import QRectF, Qt
from PySide6.QtGui import QPen
from PySide6.QtWidgets import QHBoxLayout, QWidget
import health, helping, privacy, settings
from style import WARNING, Button, accent, column, empty, painter_for, readable, text, white
from window import SMALL, Card, run_in_powershell


class Mark(QWidget):
    """A ring for what is to do, a tick in it for what is done, or a warning."""
    def __init__(self, kind):
        super().__init__()
        self.kind = kind
        self.setFixedSize(14, 16)

    def paintEvent(self, event):
        p, area = painter_for(self), QRectF(1.5, 2.5, 11, 11)
        if self.kind == "wrong":
            p.setPen(QPen(readable(WARNING), 2, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
            p.drawLine(7, 3, 7, 9)
            return p.drawPoint(7, 13)
        p.setPen(QPen(accent() if self.kind == "done" else white(0.5), 1.2))
        p.drawEllipse(area)
        if self.kind == "done":
            p.setPen(QPen(accent(), 1.6, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
            p.drawLine(4, 8, 6, 10)
            p.drawLine(6, 10, 10, 6)


class HelpCard(Card):
    is_covered = False  # by the saved conversations

    def __init__(self, app):
        super().__init__()
        self.app = app
        self.column.setSpacing(8)
        helping.on_change = self.refresh
        self.refresh()

    def refresh(self):
        try:
            empty(self.column)
        except RuntimeError:
            return  # the window changed meanwhile
        is_open = helping.is_checking or settings.get("tourOpen")
        self.setVisible(bool(is_open) and not self.is_covered)
        if helping.is_checking:
            self._checkup()
        elif is_open:
            self._tour()

    def _top(self, title, close):
        holder = QWidget()
        line = QHBoxLayout(holder)
        line.setContentsMargins(0, 0, 0, 0)
        line.addWidget(text(title, "font-weight: 600;"), 1)
        line.addWidget(Button(f"Close: {title}", close, icon="cross", look="plain", size=(22, 22), color=lambda: white(0.8)))
        self.column.addWidget(holder)

    def _line(self, kind, title, *more):
        holder = QWidget()
        across = QHBoxLayout(holder)
        across.setContentsMargins(0, 0, 0, 0)
        across.setSpacing(8)
        mark = Mark(kind)
        mark.setAccessibleName({"done": "Done", "open": "To do", "wrong": "Needs attention"}[kind])
        across.addWidget(mark, 0, Qt.AlignmentFlag.AlignTop)
        lines = column(spacing=2)
        lines.addWidget(text(title))
        for words, style in more:
            lines.addWidget(text(words, style, wrap=True))
        across.addLayout(lines, 1)
        self.column.addWidget(holder)

    def _tour(self):
        done = settings.get("tourDone")
        following = next((step for step in helping.TOUR if step not in done), None)
        self._top("Things to try" if following else "You know your way around", self._leave)
        for step, (title, sentence, _) in helping.TOUR.items():
            more = [(f"“{sentence}”", f"color: ACCENT;"), (helping.hint(step), SMALL)] if step == following else []
            self._line("done" if step in done else "open", title, *more)
        self.column.addWidget(text("In a private session I tick nothing off." if privacy.is_on else "Leave it whenever you like. “Show me around” brings it back." if following else
                                   "There is more under Skills and Connections.", SMALL, wrap=True))

    def _leave(self):
        settings.put("tourOpen", False)
        self.refresh()

    def _checkup(self):
        lines = helping.lines
        self._top("Looking…" if helping.is_looking else "Everything I can check works" if all(line[1] for line in lines) else "This is what I found", helping.close)
        for part, is_fine, words, _ in lines:
            self._line("done" if is_fine else "wrong", part, (words, SMALL if is_fine else f"font-size: 11px; color: {WARNING.name()};"))
        if helping.is_looking:
            return
        holder = QWidget()
        across = QHBoxLayout(holder)
        across.setContentsMargins(0, 0, 0, 0)
        across.setSpacing(8)
        if fix := helping.step(lines):
            words = {"permission": "Allow…", "install": "Install again…", "ai": health.FIXES.get(helping.facts.get("trouble"), "Set up…"), "network": "Network settings…",
                     "settings": "Open the settings"}[fix]
            across.addWidget(Button(words, lambda: self._help(fix), words, color=lambda: WARNING))
        across.addWidget(Button("Check again", lambda: self.app.open_help("checkup"), "Check again"))
        across.addStretch()
        self.column.addWidget(holder)

    def _help(self, fix):
        """Only after a click."""
        if fix == "install":
            self.app.window._update()
        elif fix == "ai":
            run_in_powershell(helping.facts["command"])
        elif fix == "settings":
            self.app.window.settings_button.setChecked(True)
        elif sys.platform == "win32":
            os.startfile("ms-settings:privacy-microphone" if fix == "permission" else "ms-settings:network")


class HelpRows(Card):
    """In the settings, where both are found again."""
    def __init__(self, app):
        super().__init__()
        self.row("New here?", Button("New here? Show me around", lambda: app.open_help("tour"), "Show me around"))
        self.row("Something isn't working", Button("Something isn't working: check", lambda: app.open_help("checkup"), "Check"))

"""The timeline inside the memory window: what happened, day by day, of everything or of one project."""
from dataclasses import replace
from datetime import date, datetime, timedelta
from PySide6.QtCore import QDate, QLocale, Qt
from PySide6.QtWidgets import QComboBox, QHBoxLayout, QWidget
import chronos, kept, talks, timeline
from panels import FAINT
from style import Button, column, empty, heading, scrolling, text, white

KINDS = [("", "Everything"), ("conversation", "Conversations"), ("action", "Requests"), ("note", "Notes"), ("decision", "Decisions"), ("bookmark", "Bookmarks")]
SMALL = "font-size: 10.5px; color: rgba(255,255,255,0.5);"


class EventList(QWidget):
    SHOWN = 150  # more would make the window slow

    def __init__(self, app, choose):
        super().__init__()
        self.app, self._choose, self.look, self._seen = app, choose, timeline.Look(), None
        self.project, self.kind = self._choice("Project"), self._choice("Kind")
        for value, words in KINDS:
            self.kind.addItem(words, value)
        self.project.activated.connect(lambda _: self.show_look(replace(self.look, project=self.project.currentData())))
        self.kind.activated.connect(lambda _: self.show_look(replace(self.look, kind=self.kind.currentData())))
        self.span = Button("Show all of the time", lambda: self.show_look(replace(self.look, span=timeline.Span())), " ", hint="Show all of the time")
        page, top = column(self, 8), QHBoxLayout()
        top.setSpacing(8)
        top.addStretch()
        for one in (self.project, self.kind, self.span):
            top.addWidget(one)
        top.addStretch()
        page.addLayout(top)
        inside = QWidget()
        inside.setMaximumWidth(560)
        self.lines = column(inside, 7, (12, 4, 12, 4))
        area = scrolling(inside)
        inside.setAutoFillBackground(False)  # setWidget() turns it on
        area.setAlignment(Qt.AlignmentFlag.AlignHCenter)
        page.addWidget(area, 1)
        app.state.changed.connect(self.refresh)

    @staticmethod
    def _choice(name):
        box = QComboBox()
        box.setAccessibleName(name)
        box.setStyleSheet("QComboBox { background: #232c3a; border: none; border-radius: 8px; padding: 5px 10px; font-size: 12px; } QComboBox QAbstractItemView { background: #11161f; }")
        return box

    def showEvent(self, event):
        self.show_look(getattr(self.app.state, "timeline", None) or self.look)

    def show_look(self, look):
        self.look, self._seen = look, None
        self.refresh()

    def refresh(self):
        state = self.app.state
        seen = state.acts[-1].id if state.acts else None, [talk.id for talk in state.talks], state.notes
        if not self.isVisible() or seen == self._seen:
            return
        self._seen = seen
        names = sorted(one.name for one in timeline.projects(state.notes))
        self.project.clear()
        for value, words in [("", "All projects"), *((name, name) for name in names)]:
            self.project.addItem(words, value)
        self.project.setCurrentIndex(max(0, self.project.findData(self.look.project)))
        self.kind.setCurrentIndex(max(0, self.kind.findData(self.look.kind)))
        self.span.setVisible(bool(self.look.span.title))
        self.span.change(words=f"{self.look.span.title[:1].upper()}{self.look.span.title[1:]}  ×")
        self._fill([event for event in timeline.events(self.look.project or None, self.look.span.start, self.look.span.end) if self.look.kind in ("", event.kind)])

    def _fill(self, events):
        empty(self.lines)
        if not events:
            self.lines.addWidget(text("Nothing here.", FAINT))
        day = None
        for event in events[:self.SHOWN]:
            if (at := date.fromtimestamp(event.at)) != day:
                day = at
                self.lines.addWidget(heading("Today" if at == date.today() else "Yesterday" if at == date.today() - timedelta(1) else QLocale.system().toString(QDate(at.year, at.month, at.day), QLocale.FormatType.LongFormat)))
            self.lines.addWidget(self._row(event))
        for words in (f"The latest {self.SHOWN} of {len(events)}." if len(events) > self.SHOWN else "", timeline.gap(self.look.span.start)):
            if words:
                self.lines.addWidget(text(words, FAINT, wrap=True))
        self.lines.addStretch()

    def _row(self, event):
        line = QWidget()
        across = QHBoxLayout(line)
        across.setContentsMargins(0, 0, 0, 0)
        across.setSpacing(9)
        clock, kind = text(f"{datetime.fromtimestamp(event.at):%H:%M}", SMALL), text(event.kind, SMALL)
        clock.setFixedWidth(36)
        kind.setFixedWidth(72)
        told = text(event.text, "font-size: 12px; color: rgba(255,255,255,0.85);", wrap=True)
        told.setAccessibleName(f"{event.kind}: {event.text}")
        for one in (clock, kind):
            across.addWidget(one, 0, Qt.AlignmentFlag.AlignTop)
        across.addWidget(told, 1)
        side = " · ".join(filter(None, ["private" if event.is_private else "", event.project if not self.look.project else ""]))
        if side:
            across.addWidget(text(side[:30], SMALL), 0, Qt.AlignmentFlag.AlignTop)
        if event.kind in ("decision", "bookmark"):
            across.addWidget(Button(f"Delete {event.text[:60]}", lambda: self._drop(event), icon="cross", look="plain", size=(20, 16), color=lambda: white(0.6), hint=f"Delete this {event.kind}. You can undo that under Activity."), 0, Qt.AlignmentFlag.AlignTop)
        if event.kind in ("note", "conversation", "bookmark"):
            line.setCursor(Qt.CursorShape.PointingHandCursor)
            line.mousePressEvent = lambda _: self._go(event)
        return line

    def _go(self, event):
        if event.kind == "note":
            self._choose(event.place)
        elif event.kind == "bookmark":
            if item := self._item(event):
                self.app.open_bookmark(item)
        elif talk := next((one for one in talks.everything if one.id == event.place), None):
            self.app.open_talk(talk)

    @staticmethod
    def _item(event):
        return next((item for item in chronos.everything() if item.id == event.place), None)

    def _drop(self, event):
        if item := self._item(event):
            kept.remove(item, "Deleted by hand")
        self.show_look(self.look)

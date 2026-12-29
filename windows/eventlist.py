"""The timeline inside the memory window: what happened, day by day, of everything or of one project."""
import os, threading
from dataclasses import replace
from datetime import date, datetime, timedelta
from PySide6.QtCore import QDate, QLocale, Qt, Signal
from PySide6.QtWidgets import QComboBox, QHBoxLayout, QWidget
import chronos, kept, projects, talks, timeline, versions
from panels import FAINT
from style import Button, column, empty, heading, scrolling, text, white

KINDS = [("", "Everything"), ("conversation", "Conversations"), ("action", "Requests"), ("note", "Notes"), ("decision", "Decisions"), ("bookmark", "Bookmarks"), ("commit", "Commits")]
SMALL = "font-size: 10.5px; color: rgba(255,255,255,0.5);"


class EventList(QWidget):
    SHOWN = 150  # more would make the window slow
    _came = Signal(object)  # from Git, which works beside the window

    def __init__(self, app, choose, is_open=False):
        """is_open for the page of one project, where nothing private is shown."""
        super().__init__()
        self.is_open = is_open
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
        self.file = Button("Show everything again", lambda: self.show_look(timeline.Look()), " ", hint="Show everything again")
        self.told = text("", FAINT, wrap=True)  # about a version that was saved
        self.told.setAlignment(Qt.AlignmentFlag.AlignHCenter)
        self._came.connect(lambda work: work())
        for one in (self.project, self.kind, self.span, self.file):
            top.addWidget(one)
        top.addStretch()
        page.addLayout(top)
        page.addWidget(self.told)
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
        self.show_look(not self.is_open and getattr(self.app.state, "timeline", None) or self.look)

    def show_look(self, look):
        self.look, self._seen = look, None
        self._tell("")
        self.refresh()

    def refresh(self):
        state = self.app.state
        look, seen = self.look, (state.acts[-1].id if state.acts else None, [talk.id for talk in state.talks], state.notes)
        if not self.isVisible() or seen == self._seen:
            return
        self._seen = seen
        names = sorted(one.name for one in timeline.projects(state.notes))
        self.project.clear()
        for value, words in [("", "All projects"), *((name, name) for name in names)]:
            self.project.addItem(words, value)
        self.project.setCurrentIndex(max(0, self.project.findData(self.look.project)))
        self.project.setVisible(not self.is_open)
        self.kind.setCurrentIndex(max(0, self.kind.findData(self.look.kind)))
        self.span.setVisible(bool(self.look.span.title))
        self.span.change(words=f"{self.look.span.title[:1].upper()}{self.look.span.title[1:]}  ×")
        self.file.setVisible(bool(look.file))
        self.file.change(words=f"{os.path.basename(look.file)}  ×")
        if look.file:
            self._fill([])
        else:
            self._fill([event for event in timeline.events(self.look.project or None, self.look.span.start, self.look.span.end) if self.look.kind in ("", event.kind)])
        if (look.project or look.file) and look.kind in ("", "commit"):
            threading.Thread(target=self._add_commits, args=(look, state.notes), daemon=True).start()

    def _add_commits(self, look, notes):
        """Git takes a moment."""
        found = versions.events_at(look.file, notes) if look.file else versions.events(look.project, look.span.start, look.span.end, notes)
        if found:
            self._came.emit(lambda: look is self.look and self._fill(sorted([event for event in self._events if event.kind != "commit"] + found, key=lambda event: event.at, reverse=True)))

    def _tell(self, words):
        self.told.setText(words)
        self.told.setVisible(bool(words))

    def _bring_back(self, event):
        path = self.look.file

        def work():
            words, saved = versions.bring_back(path, event.place, event.at)
            self._came.emit(lambda: (versions.note(saved), self._tell(words)))
        threading.Thread(target=work, daemon=True).start()

    def _fill(self, events):
        if self.is_open:
            events = [event for event in events if projects.is_shown(event)]
        self._events = events
        empty(self.lines)
        if not events:
            self.lines.addWidget(text("Nothing here.", FAINT))
        day = None
        for event in events[:self.SHOWN]:
            if (at := date.fromtimestamp(event.at)) != day:
                day = at
                self.lines.addWidget(heading("Today" if at == date.today() else "Yesterday" if at == date.today() - timedelta(1) else QLocale.system().toString(QDate(at.year, at.month, at.day), QLocale.FormatType.LongFormat)))
            self.lines.addWidget(self._row(event))
        for words in (f"The latest {self.SHOWN} of {len(events)}." if len(events) > self.SHOWN else "", "" if self.look.file else timeline.gap(self.look.span.start)):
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
        if event.kind == "commit" and self.look.file and not os.path.isdir(self.look.file):
            across.addWidget(Button(f"Save the version “{event.text[:60]}” beside the file", lambda: self._bring_back(event), "Save beside", look="plain", hint="Save this version as a new file beside it"), 0, Qt.AlignmentFlag.AlignTop)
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

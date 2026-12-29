"""Inside the memory window: all projects, or one of them with everything that belongs to it."""
import ntpath
from datetime import datetime
from types import SimpleNamespace
from PySide6.QtCore import Qt
from PySide6.QtWidgets import QHBoxLayout, QWidget
import activity, eventlist, projects, workspaces
from style import Button, Elided, Glass, column, empty, heading, scrolling, text

SMALL = "font-size: 11px; color: rgba(255,255,255,0.6);"


class ProjectsView(QWidget):
    def __init__(self, app, choose):
        super().__init__()
        self.app, self.project, self._seen, self._news = app, "", None, ""
        page = column(self, 8)
        self.card = Glass(18)
        self.card.setMaximumWidth(560)
        self.about = column(self.card, 9, (14, 14, 14, 14))
        page.addWidget(self.card)
        self.events = eventlist.EventList(app, choose, is_open=True)
        page.addWidget(self.events, 1)
        inside = QWidget()
        inside.setMaximumWidth(560)
        self.rows = column(inside, 7, (12, 8, 12, 8))
        self.all = scrolling(inside)
        inside.setAutoFillBackground(False)  # setWidget() turns it on
        self.all.setAlignment(Qt.AlignmentFlag.AlignHCenter)
        page.addWidget(self.all, 1)
        app.state.changed.connect(self.refresh)

    def showEvent(self, event):
        self._seen = None
        self.refresh()

    def show_project(self, name):
        self.project, self._seen, self._news = name, None, ""
        self.refresh()

    def refresh(self):
        state = self.app.state
        seen = state.acts[-1].id if state.acts else None, [talk.id for talk in state.talks], list(state.notes)
        if not self.isVisible() or seen == self._seen:
            return
        self._seen = seen
        found = projects.everything(state.notes)
        one = next((one for one in found if one.name == self.project), None)
        self.card.setVisible(bool(one))
        self.events.setVisible(bool(one))
        self.all.setVisible(not one)
        empty(self.rows)
        empty(self.about)
        if one:
            self._fill(one)
            if self.events.look.project != one.name:
                self.events.show_look(eventlist.timeline.Look(one.name))
            return
        if not found:
            self.rows.addWidget(text("No projects yet. Tell me about one, like “remember that the podcast is my project”.", SMALL, wrap=True))
        for one in found:
            self.rows.addWidget(self._line(one.name, f"{datetime.fromtimestamp(one.latest.at):%d %b %H:%M} · {one.latest.text}" if one.latest else one.facts or "Nothing has happened yet.",
                                           Button(f"Project {one.name}", lambda name=one.name: self.show_project(name), "Open")))
        self.rows.addStretch()

    def _fill(self, one):
        top = QHBoxLayout()
        name = heading(one.name)
        top.addWidget(name, 1)
        top.addWidget(Button("All projects", lambda: self.show_project(""), "All projects"))
        holder = QWidget()
        holder.setLayout(top)
        top.setContentsMargins(0, 0, 0, 0)
        self.about.addWidget(holder)
        if one.facts:
            self.about.addWidget(text(one.facts, "font-size: 12px; color: rgba(255,255,255,0.85);", wrap=True))
        for item in one.workspaces:
            words = workspaces.words(item)
            self.about.addWidget(self._line(item.name, words[:1].upper() + words[1:], Button(f"Open the workspace {item.name}", lambda item=item: self._start(item), "Open")))
        for path in one.places[:4]:
            short = ntpath.basename(path.rstrip("\\/")) or path
            self.about.addWidget(self._line(short, path, Button(f"Show {short} in its folder", lambda path=path, short=short: self.app.open_file(SimpleNamespace(path=path, name=short), in_folder=True, heard="Projects"), "Show in folder")))
        for words in (f"And {len(one.places) - 4} more places." if len(one.places) > 4 else "", self._news):
            if words:
                self.about.addWidget(text(words, SMALL, wrap=True))

    def _start(self, item):
        said, is_spoken = workspaces.start(item)
        self._news, self._seen = said if is_spoken else "", None
        activity.add("Projects", "Opened a workspace", said, level=1)
        self.refresh()

    @staticmethod
    def _line(title, more, button):
        line, told = QWidget(), column(spacing=2)
        across = QHBoxLayout(line)
        across.setContentsMargins(0, 0, 0, 0)
        told.addWidget(Elided(title, "font-size: 12.5px; font-weight: 500;"))
        told.addWidget(Elided(more, SMALL))
        across.addLayout(told, 1)
        across.addWidget(button)
        return line

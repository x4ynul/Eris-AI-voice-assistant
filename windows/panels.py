"""The activity list, the saved conversations and the usage meter."""
import threading, time
from PySide6.QtCore import QLocale, QDateTime, QTimer, Qt
from PySide6.QtGui import QGuiApplication, QPen
from PySide6.QtWidgets import QHBoxLayout, QLineEdit, QMessageBox, QProgressBar, QSizePolicy, QWidget
import activity, overview, permissions, settings, takeback, talks, usage
import provider as ai
from style import WARNING, Button, Elided, Glass, accent, column, empty, heading, row, scrolling, text, white

FAINT = "font-size: 12px; color: rgba(255,255,255,0.55);"


def when(moment):
    """The time of day, with the date if it wasn't today."""
    at, locale = QDateTime.fromSecsSinceEpoch(int(moment)), QLocale.system()
    clock = locale.toString(at.time(), QLocale.FormatType.ShortFormat)
    return clock if at.date() == QDateTime.currentDateTime().date() else f"{locale.toString(at.date(), 'd MMM')} {clock}"


def _box(parent, title, detail):
    box = QMessageBox(QMessageBox.Icon.NoIcon, settings.name(), title, parent=parent)
    box.setTextFormat(Qt.TextFormat.PlainText)
    box.setStyleSheet("QMessageBox { background: #11161f; } QPushButton { background: #232c3a; padding: 6px 16px; border-radius: 8px; }")
    box.setInformativeText(detail)
    return box


def told(parent, title, detail):
    _box(parent, title, detail).exec()


def confirmed(parent, question, detail, action):
    """Asks before something that can't be taken back."""
    box = _box(parent, question, detail)
    yes = box.addButton(action, QMessageBox.ButtonRole.AcceptRole)
    no = box.addButton("Cancel", QMessageBox.ButtonRole.RejectRole)
    box.setDefaultButton(no)
    box.setEscapeButton(no)
    box.exec()
    return box.clickedButton() is yes


class ActivityView(Glass):
    SHOWN = 100  # more would make the window slow; the file keeps 300

    def __init__(self, app):
        super().__init__()
        self.app, self._seen = app, None
        outer = column(self, 12, (16, 14, 12, 12))
        self.copy = Button("Copy diagnostics", self._copy, "Copy diagnostics",
                           hint="Versions and the last errors, for a bug report. Your requests are not included, but read it before you share it: an error can name a file.")
        self.clear = Button("Clear the activity list", activity.clear, "Clear")
        outer.addLayout(row(heading("Activity"), self.copy, self.clear))
        self.hint = text("", FAINT)
        inside, self._titles = QWidget(), {}
        inside.setObjectName("clear")
        whole, self.lines = column(inside, 12, (0, 4, 6, 8)), column(spacing=7)
        whole.addWidget(overview.OverviewCard(app, self._go))
        whole.addWidget(self.hint)
        whole.addLayout(self.lines, 1)
        self.outcome = text("", FAINT, wrap=True)
        self.outcome.hide()
        outer.addWidget(self.outcome)
        self.area = scrolling(inside)
        outer.addWidget(self.area, 1)
        app.state.changed.connect(self._refresh)

    def _go(self, job):
        """To what was done for it."""
        if title := self._titles.get(job.group):
            self.area.verticalScrollBar().setValue(title.y())

    def showEvent(self, event):
        self._refresh()

    def _undo_all(self, group):
        whole = takeback.whole(group)
        if whole and confirmed(self.window(), whole.question, whole.detail, "Undo all of it"):
            self.outcome.setText(whole.take_back())
            self.outcome.show()

    def _refresh(self):
        acts = self.app.state.acts
        if not self.isVisible() or acts is self._seen:
            return
        self._seen = acts
        empty(self.lines)
        self._titles = {}
        self.clear.setEnabled(bool(acts))
        self.hint.setText(f"Everything {settings.name()} does on this PC shows up here.")
        self.hint.setVisible(not acts)
        before, many = None, takeback.groups(acts)
        for act in acts[:-self.SHOWN - 1:-1]:
            if (act.heard, act.group) != before:
                before = act.heard, act.group
                title = Elided(f"“{' '.join(act.heard.split())}”", "font-size: 12.5px; font-weight: 500; padding-top: 8px;")
                if many.get(act.group) == act.id:
                    top, button = QWidget(), Button(f"Undo all of “{act.heard[:60]}”", lambda group=act.group: self._undo_all(group), "Undo all of it", hint="Takes back every file and note that this request changed, the last one first.")
                    across = QHBoxLayout(top)
                    across.setContentsMargins(0, 0, 0, 0)
                    across.addWidget(title, 1)
                    across.addWidget(button)
                    self.lines.addWidget(top)
                else:
                    top = title
                    self.lines.addWidget(title)
                self._titles.setdefault(act.group, top)
            self.lines.addWidget(self._row(act))
        self.lines.addStretch()

    def _row(self, act):
        line, parts = QWidget(), column(spacing=2)
        across = QHBoxLayout(line)
        across.setContentsMargins(0, 0, 0, 0)
        across.setSpacing(9)
        clock = text(when(act.time), "font-size: 10.5px; color: rgba(255,255,255,0.5);")
        clock.setFixedWidth(84)
        parts.addWidget(text(act.what, f"font-size: 12px; color: {(WARNING if act.is_held else accent()).name()};", wrap=True))
        if act.level is not None:
            parts.addWidget(text(f"Level {act.level}, {permissions.LEVELS[act.level]}", "font-size: 10.5px; color: rgba(255,255,255,0.5);"))
        if act.detail:
            detail = Elided(" ".join(act.detail.split()), "font-family: 'Cascadia Mono', Consolas, monospace; font-size: 11px; color: rgba(255,255,255,0.68);")
            detail.setAccessibleName(act.detail)
            detail.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Preferred)
            parts.addWidget(detail)
        across.addWidget(clock, 0, Qt.AlignmentFlag.AlignTop)
        across.addLayout(parts, 1)
        if activity.can_undo(act):
            across.addWidget(Button(f"Undo: {act.what}", lambda: activity.take_back(act), "Undo"), 0, Qt.AlignmentFlag.AlignTop)
        return line

    def _copy(self):
        def show(report):
            QGuiApplication.clipboard().setText(report)
            self.copy.change(words="Copied")
            QTimer.singleShot(2000, lambda: self.copy.change(words="Copy diagnostics"))

        def work():
            report = activity.report(ai.version(settings.get("provider")))
            self.app.post(lambda: show(report))
        threading.Thread(target=work, daemon=True).start()


class TalkList(QWidget):
    """The saved conversations, in place of the current one."""
    def __init__(self, app, opened):
        super().__init__()
        self.app, self._opened, self._seen = app, opened, None
        outer = column(self, 10)
        self.hint = text("", FAINT, wrap=True)
        self.search = QLineEdit()
        self.search.setPlaceholderText("Search")
        self.search.setAccessibleName("Search conversations")
        self.search.textChanged.connect(self._refresh)
        inside = QWidget()
        inside.setObjectName("clear")
        self.lines = column(inside, 4, (0, 4, 6, 8))
        self.delete_all = Button("Delete all saved conversations", lambda: self._delete(self.app.state.talks), "Delete all…")
        outer.addWidget(self.search)
        outer.addWidget(self.hint)
        outer.addWidget(scrolling(inside), 1)
        outer.addWidget(self.delete_all)
        app.state.changed.connect(self._refresh)

    def showEvent(self, event):
        self._refresh()

    def _refresh(self):
        everything, words = self.app.state.talks, self.search.text().strip()
        seen = (id(everything), words, talks.current)
        if not self.isVisible() or seen == self._seen:
            return
        self._seen = seen
        found = [talk for talk in everything if talk.contains(words)]
        empty(self.lines)
        self.search.setVisible(bool(everything))
        self.delete_all.setVisible(bool(everything))
        self.hint.setVisible(not found)
        self.hint.setText("Nothing found." if everything else "Your conversations will be listed here." if settings.get("saveTalks") else
                          "Saving conversations is switched off in the settings, under Privacy.")
        for talk in found:
            self.lines.addWidget(self._row(talk))
        self.lines.addStretch()

    def _row(self, talk):
        title = ("Another way: " if talk.is_branch else "") + " ".join(talk.title.split())
        line = QWidget()
        across = QHBoxLayout(line)
        across.setContentsMargins(0, 0, 0, 0)
        across.setSpacing(4)
        across.addWidget(TalkRow(title, when(talk.updated), talk.id == talks.current, lambda: self._opened(talk)), 1)
        across.addWidget(Button(f"Delete {title[:60]}", lambda: self._delete([talk]), icon="cross", look="plain", size=(24, 24), color=lambda: white(0.6),
                                hint="Delete this conversation"))
        return line

    def _delete(self, gone):
        question = f"Delete “{gone[0].title[:60]}”?" if len(gone) == 1 else f"Delete all {len(gone)} saved conversations?"
        if confirmed(self.window(), question, "This can't be undone.", "Delete"):
            talks.delete(gone, is_all=len(gone) == len(talks.everything))


class TalkRow(Button):
    """A title with the time under it."""
    def __init__(self, title, time, is_open, action):
        super().__init__(f"{title}, {time}", action, title, look="talk", hint=title[:300])
        self.time, self.is_open = time, is_open
        self.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Fixed)
        self.setFixedHeight(42)

    def paintEvent(self, event):
        from PySide6.QtCore import QRectF
        from style import faded, painter_for
        p, area = painter_for(self), QRectF(self.rect()).adjusted(0.5, 0.5, -0.5, -0.5)
        p.setPen(QPen(white(0.7), 1.2) if self.hasFocus() else Qt.PenStyle.NoPen)
        p.setBrush(faded(accent(), 0.13) if self.is_open else white(0.04 + 0.05 * self._glow))
        p.drawRoundedRect(area, 11, 11)
        font = self.font()
        font.setPixelSize(12)
        p.setFont(font)
        p.setPen(white(0.92))
        words = p.fontMetrics().elidedText(self.words, Qt.TextElideMode.ElideRight, self.width() - 20)
        p.drawText(QRectF(10, 5, self.width() - 20, 17), Qt.AlignmentFlag.AlignVCenter, words)
        font.setPixelSize(10)
        p.setFont(font)
        p.setPen(white(0.5))
        p.drawText(QRectF(10, 22, self.width() - 20, 15), Qt.AlignmentFlag.AlignVCenter, self.time)


class UsageMeter(QWidget):
    SMALL = "font-size: 11px; color: rgba(255,255,255,0.6);"

    def __init__(self):
        super().__init__()
        self.lines, self._seen = column(self, 9), None
        QTimer(self, interval=5000, timeout=self.refresh).start()

    def showEvent(self, event):
        self.refresh()

    def refresh(self):
        is_claude, now = settings.get("provider") in ai.REPORTS_PLAN, time.time()
        plan = usage.now.recent_plan() if is_claude else []
        seen = (is_claude, [(use.name, use.share, use.resets < now) for use in plan], usage.now.total(1), usage.now.total(7), usage.now.by_ai(), accent().name())
        if not self.isVisible() or seen == self._seen:
            return
        self._seen = seen
        empty(self.lines)
        for use in plan:
            is_over = use.resets < now
            share = 0 if is_over else use.share
            color = (WARNING if share > 0.85 else accent()).name()
            self._line(text(use.name), text("started afresh" if is_over else f"resets {when(use.resets)}", self.SMALL), text(f"{share:.0%}", f"color: {color};"))
            bar = QProgressBar()
            bar.setAccessibleName(f"{use.name} used")
            bar.setRange(0, 100)
            bar.setValue(round(share * 100))
            bar.setTextVisible(False)
            bar.setFixedHeight(4)
            bar.setStyleSheet("QProgressBar { background: rgba(255,255,255,0.09); border: none; border-radius: 2px; }"
                              f"QProgressBar::chunk {{ background: {color}; border-radius: 2px; }}")
            self.lines.addWidget(bar)
        if is_claude:
            self.lines.addWidget(text(f"Your whole Claude plan, not only {settings.name()}. As of {when(usage.now.time)}." if plan else
                                      "With a Claude plan, its limits show up here after the next answer.", self.SMALL, wrap=True))
        for title, days in [("Asked today", 1), ("Last 7 days", 7)]:
            requests, tokens = usage.now.total(days)
            self._line(text(title), text(f"{requests} request{'' if requests == 1 else 's'} · {usage.short(tokens)} tokens{usage.dollars(usage.now.cost(days))}", "color: rgba(255,255,255,0.7);"))
        if len(ais := usage.now.by_ai()) > 1:
            for name, (requests, tokens, cost) in ais:
                name = ai.title(name) if name in ai.PROVIDERS else name.removeprefix("custom ")[:20]
                self._line(text("   " + name, "color: rgba(255,255,255,0.75);"),
                           text(f"{requests} · {usage.short(tokens)} tokens{usage.dollars(cost)}", "color: rgba(255,255,255,0.7);"))
        if usage.now.cost(7) is not None:
            self.lines.addWidget(text("Costs are estimates, for AIs that charge by use. Your bill counts.", self.SMALL, wrap=True))

    def _line(self, *parts):
        holder = QWidget()  # a layout alone would stay behind when the lines are drawn again
        across = QHBoxLayout(holder)
        across.setContentsMargins(0, 0, 0, 0)
        across.addWidget(parts[0])
        across.addStretch()
        for part in parts[1:]:
            across.addWidget(part)
        self.lines.addWidget(holder)

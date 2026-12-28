"""Everything it remembers, as a constellation. Click a note to read it and see what it is linked to."""
import math, uuid
from dataclasses import replace
from datetime import date
from pathlib import Path
import numpy as np
from PySide6.QtCore import QDate, QDateTime, QEasingCurve, QEvent, QLocale, QPointF, QRectF, Qt
from PySide6.QtGui import QPen
from PySide6.QtWidgets import QComboBox, QFileDialog, QHBoxLayout, QLineEdit, QMenu, QPlainTextEdit, QToolTip, QWidget
import activity, memory, portable, recall, settings
from panels import FAINT, confirmed, told
from style import WARNING, Button, Elided, Glass, Segments, Switch, Words, accent, animate, column, empty, faded, glide, heading, painter_for, row, scrolling, text, white


def edges(notes):
    owner = {word.lower(): note.id for note in notes for word in note.also}
    owner |= {note.id: note.id for note in notes}
    found = {}
    for note in notes:
        for link in [*note.links, note.project.lower()]:
            if (other := owner.get(link)) and other != note.id:
                found[tuple(sorted((note.id, other)))] = None
    return list(found)


def places(notes, links):
    """Notes push each other apart and links pull them together. Always gives the same picture for the same notes."""
    if len(notes) < 2:
        return {note.id: (0.5, 0.5) for note in notes}
    index = {note.id: i for i, note in enumerate(notes)}
    # shortcut: every pair is compared, which is quick up to a few hundred notes; use a grid beyond that.
    steps = np.arange(len(notes))
    radius, angle = np.sqrt(steps + 1), steps * 2.39996  # a sunflower spiral, with room for everyone
    p = np.stack([np.cos(angle) * radius, np.sin(angle) * radius], axis=1)
    pairs = np.array([(index[a], index[b]) for a, b in links], dtype=int).reshape(-1, 2)
    count = 60 if len(notes) > 150 else 200
    for step in range(count):
        apart = p[:, None] - p[None]
        push = (apart / np.maximum(0.05, (apart ** 2).sum(-1, keepdims=True)) * 0.9).sum(1) - p * 0.03  # and a little gravity
        pull = (p[pairs[:, 1]] - p[pairs[:, 0]]) * 0.12
        np.add.at(push, pairs[:, 0], pull)
        np.add.at(push, pairs[:, 1], -pull)
        heat = 0.6 * (1 - step / (count * 1.1))
        p += push * np.minimum(1, heat / np.maximum(0.001, np.linalg.norm(push, axis=1, keepdims=True)))
    p = (p - p.min(0)) / np.maximum(0.001, p.max(0) - p.min(0))
    return {note.id: tuple(map(float, p[i])) for note, i in zip(notes, steps)}


class Graph(QWidget):
    def __init__(self, on_choose):
        super().__init__()
        self.on_choose, self.chosen = on_choose, None
        self.fitting = None  # the ids that a search or a kind leaves over, or None for all
        self.notes, self.edges, self.places, self._old, self._degree, self._rank = [], [], {}, {}, {}, {}
        self._progress = 1.0
        self._motion = animate(self, self._move, 600, QEasingCurve.Type.OutQuint)
        self.setMouseTracking(True)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setAccessibleName("Memory map. Use the arrow keys to move between notes.")

    def show_notes(self, notes):
        now = {note.id: self._place(note.id) for note in self.notes}
        self.notes, self.edges = notes, edges(notes)
        self.places = places(notes, self.edges)
        self._old = {id: now.get(id, (0.5, 0.5)) for id in self.places}  # new notes grow out of the middle
        self._degree = {id: 0 for id in self.places}
        for edge in self.edges:
            for id in edge:
                self._degree[id] += 1
        self._rank = {id: i for i, id in enumerate(sorted(self._degree, key=lambda id: (-self._degree[id], id)))}
        glide(self._motion, 0.0, 1.0)
        self.update()

    def _move(self, value):
        self._progress = value
        self.update()

    def _place(self, id):
        a, b = self._old.get(id, (0.5, 0.5)), self.places[id]
        return tuple(x + (y - x) * self._progress for x, y in zip(a, b))

    def _at(self, id):
        x, y = self._place(id)
        return QPointF(55 + x * (self.width() - 110), 26 + y * (self.height() - 62))

    def _near(self):
        return {b if a == self.chosen else a for a, b in self.edges if self.chosen in (a, b)}

    def _is_faded(self, id, near):
        return id not in self.fitting if self.fitting is not None else self.chosen and id != self.chosen and id not in near

    def choose(self, id):
        self.chosen = id
        self.on_choose(next((n for n in self.notes if n.id == id), None))
        self.update()

    def _under(self, point):
        gap = lambda note: math.hypot(*(self._at(note.id) - point).toTuple())
        nearest = min(self.notes, key=gap, default=None)
        return nearest if nearest and gap(nearest) < 20 else None

    def mousePressEvent(self, event):
        note = self._under(event.position())
        self.choose(None if not note or note.id == self.chosen else note.id)

    def mouseMoveEvent(self, event):
        note = self._under(event.position())
        self.setCursor(Qt.CursorShape.PointingHandCursor if note else Qt.CursorShape.ArrowCursor)
        QToolTip.showText(event.globalPosition().toPoint(), note.name, self) if note else QToolTip.hideText()

    def keyPressEvent(self, event):
        step = {Qt.Key.Key_Right: 1, Qt.Key.Key_Down: 1, Qt.Key.Key_Left: -1, Qt.Key.Key_Up: -1}.get(event.key())
        if not step or not self.notes:
            return super().keyPressEvent(event)
        ids = [note.id for note in self.notes]
        self.choose(ids[(ids.index(self.chosen) + step) % len(ids)] if self.chosen in ids else ids[0])

    def paintEvent(self, event):
        p, color, near = painter_for(self), accent(), self._near()
        at = {note.id: self._at(note.id) for note in self.notes}
        for a, b in self.edges:
            is_lit = self.chosen in (a, b)
            p.setPen(QPen(faded(color, 0.8 if is_lit else 0.22), 1.4 if is_lit else 0.8))
            p.drawLine(at[a], at[b])
        order = lambda note: -2 if note.id == self.chosen else -1 if note.id in near else self._rank[note.id]
        scale = min(1, max(0.3, math.sqrt(self.width() * self.height() / max(1, len(self.notes)) / 5000)))
        font, taken = self.font(), []
        for note in sorted(self.notes, key=order, reverse=True):
            is_chosen, is_faded = note.id == self.chosen, self._is_faded(note.id, near)
            size = scale * min(22, 9 + 2.5 * self._degree[note.id])
            p.setOpacity(0.35 if is_faded else 1)
            p.setPen(Qt.PenStyle.NoPen)
            for ring in (3, 2, 1):
                p.setBrush(faded(color, 0.10 if not is_chosen else 0.18))
                p.drawEllipse(at[note.id], size / 2 + ring * 2.5 * scale, size / 2 + ring * 2.5 * scale)
            p.setBrush(white(1) if is_chosen else color)
            p.drawEllipse(at[note.id], size / 2, size / 2)
        # Only the names that fit without covering each other: the chosen note, those linked to it, then the best connected.
        for note in sorted(self.notes, key=order):
            is_chosen, is_faded = note.id == self.chosen, self._is_faded(note.id, near)
            font.setPixelSize(11)
            font.setWeight(font.Weight.DemiBold if is_chosen else font.Weight.Normal)
            p.setFont(font)
            name = p.fontMetrics().elidedText("You" if note.id == "me" else f"\U0001f512\ufe0e {note.name}" if note.is_private else note.name, Qt.TextElideMode.ElideRight, 110)
            width = p.fontMetrics().horizontalAdvance(name) + 6
            label = QRectF(at[note.id].x() - width / 2, at[note.id].y() + 12, width, 16)
            if not is_chosen and any(label.intersects(other) for other in taken):
                continue
            taken.append(label)
            p.setOpacity(0.35 if is_faded else 1)
            p.setPen(white(0.87))
            p.drawText(label, Qt.AlignmentFlag.AlignCenter, name)
        if self.hasFocus() and not self.chosen:
            p.setOpacity(1)
            p.setPen(QPen(white(0.3), 1))
            p.drawRoundedRect(QRectF(self.rect()).adjusted(1, 1, -1, -1), 14, 14)


class Editor(Glass):
    """Changes a note by hand."""
    def __init__(self, on_save, on_cancel):
        super().__init__(18)
        self.note = None
        self.setMaximumWidth(540)
        self.name, self.project, self.at = (self._line(*words) for words in (("Name", "Name"), ("Project", "Project it belongs to"), ("2027-03-01", "Date, year first")))
        self.kind = QComboBox()
        self.kind.setAccessibleName("Kind")
        self.kind.setStyleSheet("QComboBox { background: #232c3a; border: none; border-radius: 8px; padding: 6px 10px; } QComboBox QAbstractItemView { background: #11161f; }")
        for key, title in memory.KINDS.items():
            self.kind.addItem(title, key)
        self.kind.currentIndexChanged.connect(self._fit)
        self.facts = QPlainTextEdit()
        self.facts.setAccessibleName("What I know")
        self.facts.setTabChangesFocus(True)
        self.facts.setFixedHeight(96)
        self.facts.setStyleSheet("QPlainTextEdit { background: rgba(255,255,255,0.06); border: none; border-radius: 9px; padding: 6px; }")
        self.private = Switch("", "Private: encrypted, and only sent to an AI on the internet when you allow it")
        self.private.setToolTip("Encrypted, and only sent to an AI on the internet when you allow it.")
        inside, top = column(self, 9, (14, 12, 14, 14)), QHBoxLayout()
        for one in (self.name, self.kind, self.project, self.at):
            top.addWidget(one)
        inside.addLayout(top)
        inside.addWidget(self.facts)
        inside.addLayout(row("Private", self.private, Button("Cancel", on_cancel, "Cancel", color=lambda: white(0.7)), Button("Save", on_save, "Save")))
        self.hide()

    @staticmethod
    def _line(placeholder, label):
        line = QLineEdit()
        line.setPlaceholderText(placeholder)
        line.setAccessibleName(label)
        return line

    def _fit(self):
        is_event = self.kind.currentData() == "event"
        self.at.setVisible(is_event)
        self.project.setVisible(not is_event)

    def show_note(self, note):
        self.note = note
        self.name.setText(note.name)
        self.name.setEnabled(note.id != "me")
        self.project.setText(note.project)
        self.at.setText(note.date or "")
        self.kind.setCurrentIndex(list(memory.KINDS).index(note.kind))
        self.facts.setPlainText(note.facts)
        self.private.setChecked(note.is_private)
        self._fit()
        self.show()

    def changed(self):
        at = self.at.text().strip()
        return replace(self.note, name=self.name.text(), project=memory.clean(self.project.text()), kind=self.kind.currentData(), date=at or None,
                       facts=self.facts.toPlainText().strip(), is_private=self.private.isChecked())


class MemoryView(QWidget):
    def __init__(self, app):
        super().__init__()
        self.app, self._shown, self._note, self._kind, self._shows_past = app, None, None, None, False
        self.graph = Graph(self._read)
        self.nothing = text("Nothing to remember yet\n\nTell me something worth keeping, like “my dog is called Rex” or “the tax files are in Documents”.",
                            "font-size: 14px; color: rgba(255,255,255,0.7);", wrap=True)
        self.nothing.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.nothing.setContentsMargins(60, 0, 60, 0)
        # The search, the map or what has changed, and how much it knows of each kind.
        self.words = QLineEdit()
        self.words.setPlaceholderText("Search")
        self.words.setAccessibleName("Search the memory")
        self.words.setMaximumWidth(200)
        self.words.textChanged.connect(self._filter)
        self.words.returnPressed.connect(self._first)
        self.views = Segments("Memory view", [(False, "Map"), (True, "Changes")], False, self._switch)
        self.views.setFixedWidth(150)
        self.more = Button("More", self._menu, "•••", hint="Export, import or forget everything")
        self.tools, self.kinds = QWidget(), QHBoxLayout()
        lines, top = column(self.tools, 8, (12, 10, 12, 0)), QHBoxLayout()
        for line in (top, self.kinds):
            line.setSpacing(8)
            lines.addLayout(line)
        top.addStretch()
        for one in (self.words, self.views, self.more):
            top.addWidget(one)
        top.addStretch()
        self.past_lines = QWidget()
        self.past_lines.setMaximumWidth(560)
        self.past_inside = column(self.past_lines, 7, (12, 4, 12, 4))
        self.past = scrolling(self.past_lines)
        self.past_lines.setAutoFillBackground(False)  # setWidget() turns it on
        self.past.setAlignment(Qt.AlignmentFlag.AlignHCenter)
        self.card = Glass(18)
        self.card.setMaximumWidth(540)
        inside = column(self.card, 8, (14, 12, 14, 14))
        self.name, self.also, self.facts = Elided("", "font-size: 14px; font-weight: 600;"), Elided("", "font-size: 11px; color: rgba(255,255,255,0.55);"), Words(tallest=96)
        self.source, self.about, self.clash = text("", "", wrap=True), text("", FAINT, wrap=True), text("", f"font-size: 11px; color: {WARNING.name()};", wrap=True)
        self.change = Button("Change", self._edit, "Change")
        self.forget = Button("Forget", self._forget, "Forget", color=lambda: WARNING, hint="Deletes this note. You can undo that under Activity.")
        top = row(self.name, self.change, self.forget)
        top.insertWidget(1, self.also)
        inside.addLayout(top)
        for one in (self.facts, self.source, self.about, self.clash):
            inside.addWidget(one)
        self.same, self.join = Elided("", FAINT), Button("Make one note", self._join, "Make one note")
        inside.addLayout(row(self.same, self.join))
        self.editor = Editor(self._save, self._close_editor)
        page = column(self, 12, (0, 0, 0, 14))
        page.addWidget(self.tools)
        for one in (self.graph, self.past, self.nothing):
            page.addWidget(one, 1)
        for one in (self.card, self.editor):
            middle = QHBoxLayout()
            middle.addStretch(1)
            middle.addWidget(one, 100)
            middle.addStretch(1)
            page.addLayout(middle)
        for one in (self.card, self.past, self.tools):
            one.hide()
        self.bring = Button("Import…", self._import, "Import…")
        page.addWidget(self.bring, 0, Qt.AlignmentFlag.AlignHCenter)
        app.state.changed.connect(self._refresh)

    def showEvent(self, event):
        self.app.refresh_notes()

    def _refresh(self):
        notes = self.app.state.notes
        if not self.isVisible() or self._shown == notes:
            return
        self._shown = list(notes)
        self.tools.setVisible(bool(notes))
        self.nothing.setVisible(not notes)
        self.bring.setVisible(not notes)
        self.graph.show_notes(self._shown)
        count = {kind: sum(n.kind == kind for n in notes) for kind in memory.KINDS}
        if not count.get(self._kind):
            self._kind = None
        empty(self.kinds)
        self.kinds.addStretch()
        for kind, title in memory.KINDS.items():
            if count[kind]:
                self.kinds.addWidget(Button(f"{title}, {count[kind]} notes", lambda kind=kind: self._choose_kind(kind), f"{title} {count[kind]}", color=lambda kind=kind: accent() if self._kind == kind else white(0.6)))
        self.kinds.addStretch()
        self._filter()
        if self.editor.isHidden():  # otherwise what the user is writing would be gone
            self.graph.choose(self.graph.chosen if self.graph.chosen in self.graph.places else None)

    # Which notes are shown, and how

    def _choose_kind(self, kind):
        self._kind = None if self._kind == kind else kind
        self.tools.update()
        self._filter()

    def _filter(self, _=None):
        words, notes = self.words.text().strip().lower(), [n for n in self._shown or [] if self._kind in (None, n.kind)]
        if words:
            by_words = {n.id for n in memory.search(words, notes)}
            notes = [n for n in notes if n.id in by_words or any(words in one.lower() for one in (n.name, n.facts, n.project, *n.also))]
        self.graph.fitting = {n.id for n in notes} if words or self._kind else None
        self.graph.update()
        self._show_view(notes)

    def _first(self):
        if first := next((n for n in self._shown or [] if self.graph.fitting is None or n.id in self.graph.fitting), None):
            self.graph.choose(first.id)

    def _switch(self, shows_past):
        self._shows_past = shows_past
        self._filter()

    def _show_view(self, notes):
        """The map, or what was learned and what no longer holds, the latest first."""
        self.graph.setVisible(bool(self._shown) and not self._shows_past)
        self.past.setVisible(bool(self._shown) and self._shows_past)
        empty(self.past_inside)
        if not self._shows_past:
            return
        lines = sorted(((at, note, line, is_gone) for note in notes for at, line, is_gone in note.past or [[note.created or 0, note.facts, False]]), key=lambda one: -one[0])[:300]
        month = None
        for at, note, line, is_gone in lines:
            title = QLocale.system().toString(QDateTime.fromSecsSinceEpoch(int(at)).date(), "MMMM yyyy")
            if title != month:
                month = title
                self.past_inside.addWidget(heading(title))
            words = line.replace("[[", "").replace("]]", "")
            told = text(words, f"font-size: 12px; color: rgba(255,255,255,{0.45 if is_gone else 0.85}); {'text-decoration: line-through;' if is_gone else ''}", wrap=True)
            told.setAccessibleName(f"{note.name}: {'no longer: ' if is_gone else ''}{words}")
            name = Elided("You" if note.id == "me" else note.name, f"font-size: 12px; font-weight: 600; color: {accent().name()};")
            name.setFixedWidth(110)
            one = QHBoxLayout()
            one.setSpacing(10)
            one.addWidget(name, 0, Qt.AlignmentFlag.AlignTop)
            one.addWidget(told, 1)
            holder = QWidget()
            holder.setLayout(one)
            one.setContentsMargins(0, 0, 0, 0)
            holder.setCursor(Qt.CursorShape.PointingHandCursor)
            holder.mousePressEvent = lambda event, id=note.id: self.graph.choose(id)
            self.past_inside.addWidget(holder)
        self.past_inside.addStretch()

    # One note

    def _read(self, note):
        self._note = note
        self.editor.hide()
        self.card.setVisible(bool(note))
        if not note:
            return
        self.name.setText("You" if note.id == "me" else note.name)
        self.also.setText(", ".join(note.also))
        self.facts.setPlainText(note.facts.replace("[[", "").replace("]]", ""))
        self.source.setText(f"{memory.CONFIDENCE[note.confidence]}. From {memory.named(note.sources)}." if note.sources else f"{memory.CONFIDENCE[note.confidence]}.")
        self.source.setStyleSheet(f"font-size: 11px; color: {WARNING.name() if note.confidence == memory.UNSURE else 'rgba(255,255,255,0.55)'};")
        at = memory.day(note.date)
        self.about.setText(" · ".join(filter(None, [memory.KINDS[note.kind] + (f" on {QLocale.system().toString(QDate(at.year, at.month, at.day), QLocale.FormatType.LongFormat)}" if at else ""),
                                                   note.project and f"Part of {note.project}", "Private: encrypted, and only sent with your OK" if note.is_private else ""])))
        clash = next(iter(recall.clashes(note.facts)), None)
        self.clash.setText(f"These can't both be true: “{clash[0]}” and “{clash[1]}”" if clash else "")
        self.clash.setVisible(bool(clash))
        self._twin = next(iter(recall.twins(note, self._shown or [])), None)
        self.same.setText(f"Seems to be the same as “{self._twin.name}”." if self._twin else "")
        self.same.setVisible(bool(self._twin))
        self.join.setVisible(bool(self._twin))

    def _change(self, what, work, problem):
        """Every change made here can be taken back under Activity. Returns whether it was made."""
        key = self._note and self._note.key
        if not activity.change_notes(what, work):
            self.app.report(problem)
            return False
        self.app.refresh_notes()
        self.graph.choose(next((n.id for n in self.app.state.notes if n.key == key), None))
        return True

    def _edit(self):
        self.card.hide()
        self.editor.show_note(self._note)

    def _close_editor(self):
        self.editor.hide()
        self.card.setVisible(bool(self._note))

    def _save(self):
        new, old, problems = self.editor.changed(), self.editor.note, []
        activity.change_notes(f"Change {old.name}", lambda: problems.append(memory.edit(new, old) if new.facts else None if memory.remove(old) else "I couldn't change that note."))
        if problem := problems[0] if problems else "I can't open my notes at the moment.":
            return told(self, "I didn't change the note", problem)
        self.editor.hide()
        self.app.refresh_notes()
        self.graph.choose(next((n.id for n in self.app.state.notes if n.key == old.key), None))

    def _join(self):
        twin, note = self._twin, self._note
        self._change(f"Join {twin.name} and {note.name}", lambda: memory.merge(twin, note), "I couldn't make one note of them.")

    def _forget(self):
        self._change(f"Forget {self._note.name}", lambda: memory.remove(self._note), "I couldn't delete that note.")

    # All of them

    def _menu(self):
        menu = QMenu(self)
        menu.setStyleSheet("QMenu { background: #11161f; border: 1px solid #2a3442; padding: 4px; } QMenu::item { padding: 6px 18px; } QMenu::item:selected { background: #232c3a; }")
        menu.addAction("Export…", self._export)
        menu.addAction("Import…", self._import)
        menu.addSeparator()
        menu.addAction("Forget everything…", self._forget_everything)
        menu.exec(self.more.mapToGlobal(self.more.rect().bottomLeft()))

    def _forget_everything(self):
        files = " The old note files in the folder Eris\\memory stay; delete them in Explorer if you want them gone, too." if memory.folder().is_dir() else ""
        if not confirmed(self, "Forget everything?", f"This deletes all {len(self._shown or [])} notes for good, also the private ones. It can't be undone. Conversations and reports stay.{files}", "Forget everything"):
            return
        if not memory.forget_everything():
            return self.app.report("I couldn't delete the notes. Another program may be using them.")
        activity.forget_notes()
        self.graph.choose(None)
        self.app.refresh_notes()

    def _export(self):
        with_private = any(n.is_private for n in self._shown or []) and confirmed(
            self, "Also export the private notes?", "The file is not encrypted: anyone who has it can read them. With Cancel, only the other notes are exported.", "Also the private ones")
        file, _ = QFileDialog.getSaveFileName(self, "Export", f"Eris memory {date.today().isoformat()}.json", "Memory (*.json)")
        if not file:
            return
        draft = Path(f"{file}.{uuid.uuid4().hex}.tmp")
        try:
            draft.write_text(portable.pack(with_private), "utf-8")
            draft.replace(file)
        except (OSError, ValueError):
            draft.unlink(missing_ok=True)
            self.app.report("I couldn't save the file.")

    def _import(self):
        file, _ = QFileDialog.getOpenFileName(self, "Import", "", "Memory (*.json)")
        if not file:
            return
        try:
            if Path(file).stat().st_size >= 20_000_000:
                raise portable.Problem("That file is too big.")
            notes, identity = portable.unpack(Path(file).read_bytes())
        except (OSError, portable.Problem) as problem:
            return self.app.report(str(problem) if isinstance(problem, portable.Problem) else "I couldn't read that file.")
        if not confirmed(self, "Import one note?" if len(notes) == 1 else f"Import {len(notes)} notes?", "They are added to what I know, and marked as imported. Only do this with a file that you trust: "
                         "your AI will take them as facts. You can undo it under Activity.", "Import"):
            return
        lost = []
        activity.change_notes(f"Import {Path(file).name}", lambda: lost.append(portable.add(notes)))
        if identity and confirmed(self, "Also take over the names, silent phrase and pace?", "They are in the file, too, and replace what is set here.", "Take over"):
            for key, value in identity.items():
                settings.put(key, value)
        self.app.refresh_notes()
        if not lost or lost[0]:
            self.app.report(f"I couldn't save {lost[0] if lost else 'any'} of the notes.")

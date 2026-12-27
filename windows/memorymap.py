"""Everything it remembers, as a constellation. Click a note to read it and see what it is linked to."""
import math
import numpy as np
from PySide6.QtCore import QEasingCurve, QEvent, QPointF, QRectF, Qt
from PySide6.QtGui import QPen
from PySide6.QtWidgets import QToolTip, QWidget
import memory
from style import WARNING, Button, Elided, Glass, Words, accent, animate, column, faded, glide, painter_for, row, text, white


def edges(notes):
    owner = {word.lower(): note.id for note in notes for word in note.also}
    owner |= {note.id: note.id for note in notes}
    found = {}
    for note in notes:
        for link in note.links:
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
            is_chosen, is_faded = note.id == self.chosen, self.chosen and note.id != self.chosen and note.id not in near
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
            is_chosen, is_faded = note.id == self.chosen, self.chosen and note.id != self.chosen and note.id not in near
            font.setPixelSize(11)
            font.setWeight(font.Weight.DemiBold if is_chosen else font.Weight.Normal)
            p.setFont(font)
            name = p.fontMetrics().elidedText("You" if note.id == "me" else note.name, Qt.TextElideMode.ElideRight, 110)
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


class MemoryView(QWidget):
    def __init__(self, app):
        super().__init__()
        self.app, self._shown = app, None
        self.graph = Graph(self._read)
        self.nothing = text("Nothing to remember yet\n\nTell me something worth keeping, like “my dog is called Rex” or “the tax files are in Documents”.",
                            "font-size: 14px; color: rgba(255,255,255,0.7);", wrap=True)
        self.nothing.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.nothing.setContentsMargins(60, 0, 60, 0)
        self.card = Glass(18)
        self.card.setMaximumWidth(540)
        inside = column(self.card, 8, (14, 12, 14, 14))
        self.name, self.also, self.facts = Elided("", "font-size: 14px; font-weight: 600;"), Elided("", "font-size: 11px; color: rgba(255,255,255,0.55);"), Words(tallest=96)
        self.forget = Button("Forget", self._forget, "Forget", color=lambda: WARNING, hint="Moves this note to the Recycle Bin")
        top = row(self.name, self.forget)
        top.insertWidget(1, self.also)
        inside.addLayout(top)
        inside.addWidget(self.facts)
        page = column(self, 12, (0, 0, 0, 14))
        page.addWidget(self.graph, 1)
        page.addWidget(self.nothing, 1)
        page.addWidget(self.card)
        self.card.hide()
        app.state.changed.connect(self._refresh)

    def showEvent(self, event):
        self.app.refresh_notes()

    def _refresh(self):
        notes = self.app.state.notes
        if not self.isVisible() or self._shown == notes:
            return
        self._shown = list(notes)
        self.graph.setVisible(bool(notes))
        self.nothing.setVisible(not notes)
        self.graph.show_notes(self._shown)
        self.graph.choose(self.graph.chosen if self.graph.chosen in self.graph.places else None)

    def _read(self, note):
        self._note = note
        self.card.setVisible(bool(note))
        if note:
            self.name.setText("You" if note.id == "me" else note.name)
            self.also.setText(", ".join(note.also))
            self.facts.setPlainText(note.facts.replace("[[", "").replace("]]", ""))

    def _forget(self):
        if not memory.forget(self._note.name):
            return self.app.report("I couldn't delete that note. Another app may be using the file.")
        self.graph.choose(None)
        self.app.refresh_notes()

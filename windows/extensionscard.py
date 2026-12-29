"""The extensions: what is installed, what comes along with Eris, and all that a new one wants before it is added. The same as in Sources/ExtensionsCard.swift."""
from PySide6.QtWidgets import QFileDialog, QHBoxLayout, QLineEdit, QWidget
import extension, extensions
from panels import confirmed
from skillsview import _by_hand
from style import WARNING, Button, Words, column, dress, empty, row, text, white
from window import Card

_BAD = f"font-size: 11px; color: {WARNING.name()};"


class ExtensionsCard(Card):
    def __init__(self):
        super().__init__()
        self._files = self._offer = None  # what the user is looking at. It is read once, so what is added is what was on the screen
        self._answers = {}
        self.column.addWidget(text("Extensions"))
        self.lines = column(spacing=9)
        self.column.addLayout(self.lines)
        self.news = self.note("")
        extensions.on_change = self._changed
        self._show()

    def _changed(self):
        try:
            if not self._offer:
                self._show()
        except RuntimeError:  # the window was built anew
            extensions.on_change = lambda: None

    def _tell(self, words, is_bad=False):
        self.news.setText(words)
        dress(self.news, _BAD if is_bad else "font-size: 11px; color: rgba(255,255,255,0.6);")
        self.news.setVisible(bool(words))

    def _add(self, *widgets):
        """One line of the card."""
        holder = QWidget()
        line = QHBoxLayout(holder)
        line.setContentsMargins(0, 0, 0, 0)
        for widget in widgets:
            line.addWidget(widget, int(isinstance(widget, QLineEdit)))
        if not isinstance(widgets[0], QLineEdit):
            line.addStretch()
        self.lines.addWidget(holder)

    def _small(self, words, is_bad=False):
        self.lines.addWidget(text(words, _BAD if is_bad else "font-size: 11px; color: rgba(255,255,255,0.6);", wrap=True))

    def _show(self):
        empty(self.lines)
        if self._offer:
            return self._look()
        kept, here = extensions.everything(), [one for one in extensions.offered() if one.system in ("", extension.SYSTEM)]
        for one in kept:
            new = next((new for new in here if new.id == one.id and one.now and extension.updates.is_newer(new.version, one.now.version)), None)
            holder = QWidget()
            holder.setLayout(row(f"{one.name} {one.now.version if one.now else ''}".strip(), *([Button(f"Update {one.name}", lambda new=new: self.bring(extensions.shelf / new.id), "Update…")] if new else []),
                                 Button(f"Remove {one.name}", lambda one=one: self._remove(one), "Remove")))
            self.lines.addWidget(holder)
            self._small(one.now.about if one.now else "Its files can't be read any more.")
        others = [one for one in here if all(other.id != one.id for other in kept)]
        if others:
            self.lines.addWidget(text("Come along with Eris", "font-size: 11px; font-weight: 500; color: rgba(255,255,255,0.7);"))
        for one in others:
            holder = QWidget()
            holder.setLayout(row(one.name, Button(f"Add {one.name}", lambda one=one: self.bring(extensions.shelf / one.id), "Add…")))
            self.lines.addWidget(holder)
            self._small(one.about)
        self._small("An extension brings skills and connections that somebody made. You see all it wants before it is added, and it can't give itself more. Nothing is downloaded.")
        self._add(Button("Add an extension from a file", self._choose, "From a file…"))

    def _look(self):
        one, kept = self._offer, extensions.find(self._offer.id)
        old, problem = kept and kept.now, extensions.problem(one)
        self.lines.addWidget(text(f"{one.name} {one.version}"))
        self._small(one.about)
        self._small(f"By {one.author}. Anyone could have written that name.")
        for setting in one.settings:
            self.lines.addWidget(text(setting.question, wrap=True))
            line = QLineEdit(self._answers.get(setting.name, setting.value))
            line.setPlaceholderText("~/Documents/…" if setting.is_folder else "https://…")
            line.setAccessibleName(setting.question)
            line.editingFinished.connect(lambda line=line, name=setting.name: self._fill(name, line.text()))
            self._add(line, *([Button("Choose a folder", lambda name=setting.name: self._folder(name), "Choose…")] if setting.is_folder else []))
        if not one.missing:
            if old:
                news = one.news(old)
                self._small("\n".join(news) or "It wants nothing that it didn't want before.", bool(news))
                if changed := extensions.changed(one.id):
                    self._small(f"You changed {' and '.join(f'“{mine.name}”' for mine in changed)}. That stays as it is.")
            self.lines.addWidget(Words(one.words, tallest=260))
        self._small(problem or "Read all of it. Adding it approves these skills and connections, as they stand here.", bool(problem))
        name = "Update" if kept else "Add"
        self._add(Button("Cancel", self._close, "Cancel", color=lambda: white(0.7)), *([] if problem else [_by_hand(f"{name} {one.name}", lambda: self._take(one), name, color=lambda: WARNING)]))

    # Doing

    def _choose(self):
        file, _ = QFileDialog.getOpenFileName(self, "The zip file or the extension.json of an extension", "", "Extension (*.zip extension.json)")
        if file:
            self.bring(file)

    def bring(self, place):
        self._tell("")
        try:
            self._files = extension.read(place)
            self._answers = extensions.given(extension.Extension(self._files).id)
            self._offer = extension.Extension(self._files, self._answers)
        except extension.Problem as problem:
            return self._tell(f"I can't add that. {problem}", True)
        self._show()

    def _fill(self, name, value):
        if not self._offer or value == next((one.value for one in self._offer.settings if one.name == name), None):
            return
        self._answers = {**self._answers, name: value}
        try:
            self._offer = extension.Extension(self._files, self._answers)
            self._tell("")
        except extension.Problem as problem:
            return self._tell(str(problem), True)
        self._later()

    def _later(self):
        """Not at once: the text box that is about to go is still at work."""
        from PySide6.QtCore import QTimer
        QTimer.singleShot(0, self, self._show)

    def _folder(self, name):
        if place := QFileDialog.getExistingDirectory(self, "Choose a folder"):
            self._fill(name, place)

    def _close(self):
        self._offer = self._files = None
        self._tell("")
        self._later()

    def _take(self, one):
        if one is not self._offer:
            return
        if problem := extensions.add(one):
            return self._tell(problem, True)
        self._close()
        keys = [mine.name for mine in one.connections if mine.id in one.keys]
        self._tell(f"“{one.name}” is ready." + (f" Now enter the key for {' and '.join(keys)} under Connections." if keys else "") + (" Its tools are off until you look at them." if one.connections else ""))

    def _remove(self, one):
        if confirmed(self.window(), f"Remove “{one.name}”?", "Its skills, connections and keys go as well. Skills you changed stay.", "Remove"):
            self._tell(extensions.remove(one.id))

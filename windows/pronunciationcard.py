"""The list of pronunciations, and a way to add to it. The same as in Sources/Pronunciation.swift."""
from PySide6.QtWidgets import QHBoxLayout, QLineEdit, QWidget
import pronunciation
from style import WARNING, Button, column, dress, empty, row, text
from window import SMALL, Card


class PronunciationCard(Card):
    HINT = "How a word sounds when it is spoken. Text stays as it is. Or say “say Nguyen as Win”."

    def __init__(self):
        super().__init__()
        self.column.addWidget(text("Pronunciation"))
        self.lines = column(spacing=8)
        self.column.addLayout(self.lines)
        self.word, self.sound = QLineEdit(), QLineEdit()
        across = QHBoxLayout()
        for line, label, example in ((self.word, "Word", "Nguyen"), (self.sound, "Sounds like", "Win")):
            line.setAccessibleName(label)
            line.setPlaceholderText(example)
            line.returnPressed.connect(self._add)
            across.addWidget(line, 1)
        across.addWidget(Button("Add this pronunciation", self._add, "Add"))
        self.column.addLayout(across)
        self.hint = self.note(self.HINT)
        self._show()

    def showEvent(self, event):
        self._show()  # it can also be changed by voice

    def _show(self):
        empty(self.lines)
        for word, sound in sorted(pronunciation.everything().items()):
            holder = QWidget()
            holder.setLayout(row(f"{word}: “{sound}”", Button(f"Remove the pronunciation of {word}", lambda word=word: (pronunciation.remove(word), self._show()), "Remove")))
            self.lines.addWidget(holder)

    def _add(self):
        problem = pronunciation.add(self.word.text(), self.sound.text())
        self.hint.setText(problem or self.HINT)
        dress(self.hint, f"font-size: 11px; color: {WARNING.name()};" if problem else SMALL)
        if not problem:
            self.word.clear()
            self.sound.clear()
            self._show()

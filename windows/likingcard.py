"""What was kept about how the user likes answers, each with a way to remove it. The same as LikingList in Sources/Liking.swift."""
from PySide6.QtWidgets import QWidget
import liking
from style import Button, column, empty, row, text
from window import Card


class LikingCard(Card):
    def __init__(self):
        super().__init__()
        self.column.addWidget(text("Answers"))
        self.lines = column(spacing=8)
        self.column.addLayout(self.lines)
        self.note("How you like answers, only as you said it: “always give me metric units”, or “shorter next time” after an answer. It changes words, never what may be done.")
        self._show()

    def showEvent(self, event):
        self._show()  # it is changed by voice

    def _show(self):
        empty(self.lines)
        for one in liking.everything():
            holder = QWidget()
            holder.setLayout(row(one, Button(f"Remove “{one}”", lambda one=one: (liking.remove(one), self._show()), "Remove")))
            self.lines.addWidget(holder)

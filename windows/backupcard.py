"""Backing up everything, and bringing it back, in the settings under Privacy. The same as at the end of Sources/Backup.swift."""
import uuid
from datetime import date
from pathlib import Path
from PySide6.QtWidgets import QCheckBox, QDialogButtonBox, QFileDialog, QLineEdit, QMessageBox
import backup, privacy, settings
from panels import _box, told
from style import Button
from window import Card


def _asked(box, action):
    yes, no = box.addButton(action, QMessageBox.ButtonRole.AcceptRole), box.addButton("Cancel", QMessageBox.ButtonRole.RejectRole)
    box.setEscapeButton(no)
    box.setDefaultButton(yes)
    box.exec()
    return box.clickedButton() is yes


def _password(parent, title, detail, action, is_new):
    """None if the user cancels. Typed twice for a new one."""
    typed, wrong = ["", ""], ""
    while True:
        box, lines = _box(parent, title, f"{wrong}\n\n{detail}" if wrong else detail), []
        grid, buttons = box.layout(), box.findChild(QDialogButtonBox)
        grid.removeWidget(buttons)  # they come after the fields
        for i, name in enumerate(("Password", "The same again") if is_new else ("Password",)):
            line = QLineEdit(typed[i])
            line.setEchoMode(QLineEdit.EchoMode.Password)
            line.setPlaceholderText(name)
            line.setAccessibleName(name)
            grid.addWidget(line, grid.rowCount(), 0, 1, -1)
            lines.append(line)
        grid.addWidget(buttons, grid.rowCount(), 0, 1, -1)
        lines[0].setFocus()
        if not _asked(box, action):
            return None
        typed = [line.text() for line in lines]
        wrong = is_new and backup.problem(*typed)
        if not wrong:
            return typed[0]


class BackupCard(Card):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.row("Back up everything", Button("Back up everything", self._save, "Back up…"))
        self.row("Restore a backup", Button("Restore a backup", self._restore, "Restore…"))
        self.note("One encrypted file with your notes, also the private ones, and your skills, workspaces, decisions, pronunciations and settings. Keys, permissions, your own description of the manner, conversations, bookmarks and the activity are not in it.")

    def _save(self):
        password = _password(self.window(), "Back up everything", f"Choose a password of at least {backup.SHORTEST} characters for the file. I don't keep it, and without it nobody can open the backup, not even you.", "Continue", True)
        if password is None:
            return
        file, _ = QFileDialog.getSaveFileName(self, "Back up everything", f"Eris {date.today().isoformat()}.{backup.ENDING}", f"Backup (*.{backup.ENDING})")
        if not file:
            return
        draft = Path(f"{file}.{uuid.uuid4().hex}.tmp")
        try:
            draft.write_bytes(backup.seal(backup.pack(), password))
            draft.replace(file)
        except (OSError, ValueError, backup.Problem) as problem:
            draft.unlink(missing_ok=True)
            told(self.window(), "I couldn't make the backup", str(problem))

    def _restore(self):
        window = self.window()
        if privacy.is_on:
            return told(window, "This is a private session", "I can't keep anything now. End it first, then restore.")
        file, _ = QFileDialog.getOpenFileName(self, "Restore a backup", "", f"Backup (*.{backup.ENDING})")
        name = Path(file).name
        password = file and _password(window, "Restore a backup", f"The password of “{name}”. You see what is in it before anything changes.", "Open", False)
        if not file or password is None:
            return
        try:
            if Path(file).stat().st_size >= 30_000_000:
                raise backup.Problem("That file is too big.")
            new = backup.news(backup.read(backup.open_(Path(file).read_bytes(), password)))
        except (OSError, backup.Problem) as problem:
            return told(window, "I couldn't restore that", str(problem))
        names = ", ".join(sorted(backup.SETTINGS[key] for key in new.settings))
        if new.is_empty and not names:
            return told(window, "Everything in it is here already", "Nothing was changed.")
        box = _box(window, "Restore this backup?", new.words + (f"\n\nSettings that differ: {names}." if names else "") + "\n\nNothing you have is replaced. Only do this with a backup of your own. "
                   "Notes, workspaces and decisions can be undone under Activity; skills wait for your approval.")
        also = QCheckBox("Also replace settings that differ")
        if names:
            box.setCheckBox(also)
        if not _asked(box, "Restore"):
            return
        lost = backup.add(new, name)
        if also.isChecked():
            for key, value in new.settings.items():
                settings.put(key, value)
        self.app.refresh_notes()
        if lost:
            told(window, "Not everything was restored", f"I couldn't save {lost} of the things in it.")

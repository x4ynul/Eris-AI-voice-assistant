"""Everything Eris has been taught: see it, try it without doing it, change it, or go back to how it was. The same as in Sources/SkillsView.swift."""
import copy, os, uuid
from pathlib import Path
from PySide6.QtCore import Qt
from PySide6.QtWidgets import QComboBox, QFileDialog, QHBoxLayout, QLineEdit, QMenu, QPlainTextEdit, QStackedWidget, QWidget
import activity, forge, skill, teach, worker
from panels import FAINT, TalkRow, confirmed, told, when
from workspacesview import WorkspaceList
from style import WARNING, Button, Elided, Glass, Switch, Words, accent, column, empty, heading, row, scrolling, text, white

_HINTS = {"do": "dim the screen", "say": "Enjoy the film", "run": "Start-Process 'https://…'", "ai": "Tell me the weather in Berlin", "ask": "Shall I go on?", "use": "Movie time",
          "move": "~/Downloads/a.pdf", "copy": "~/Downloads/a.pdf", "wait": "5"}
_MENU = "QMenu { background: #11161f; border: 1px solid #2a3442; padding: 4px; } QMenu::item { padding: 6px 18px; } QMenu::item:selected { background: #232c3a; }"
_QUIET = lambda: white(0.7)


def _by_hand(label, action, words, color=accent):
    """Approves something. The keyboard can't press it, so that no stray or made-up key press counts."""
    button = Button(label, action, words, color=color)
    button.setFocusPolicy(Qt.FocusPolicy.NoFocus)
    return button


def _line(words, placeholder, label, then):
    line = QLineEdit(words)
    line.setPlaceholderText(placeholder)
    line.setAccessibleName(label)
    line.setCursorPosition(0)  # a long one shows its beginning
    line.textEdited.connect(then)
    return line


class SkillsView(QWidget):
    def __init__(self, app):
        super().__init__()
        self.app, self._shown, self._chosen, self._is_trial = app, None, None, False
        self.draft = self._original = None  # what is being changed, and the id it had
        suggests = Switch("suggestSkills", "Suggest skills")
        suggests.setToolTip("Offers to make a skill when you ask for the same thing for the third time. Only a fingerprint of the words is kept.")
        self.tools = QWidget()
        self.tools.setLayout(row(heading("Skills"), text("Suggest skills", FAINT), suggests, Button("Import a skill", self._bring_in, "Import…"),
                                 Button("New skill", lambda: self._begin(skill.Skill("", [skill.Step("do", "")]), None), "New")))
        self.nothing = text("No skills yet\n\nTeach me one, like “when I say movie time, dim the screen and turn on silent mode”. Or do something with me, then say “remember how you did that”.",
                            "font-size: 14px; color: rgba(255,255,255,0.7);", wrap=True)
        self.nothing.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.nothing.setContentsMargins(60, 0, 60, 0)
        inside = QWidget()
        inside.setObjectName("clear")
        self.lines = column(inside, 7, (0, 4, 6, 8))
        self.list = scrolling(inside)

        self.card = Glass(18)
        lines = column(self.card, 9, (14, 12, 14, 14))
        self.name, self.about = Elided("", "font-size: 14px; font-weight: 600;"), text("", FAINT, wrap=True)
        self.on = Switch("", "On")
        self.on.clicked.connect(lambda on: forge.turn(self._chosen, on))
        self.more = Button("More", self._menu, "•••", hint="Export, earlier versions, delete")
        self.words, self.warning = Words(tallest=210), text("", f"font-size: 11px; color: {WARNING.name()};", wrap=True)
        lines.addLayout(row(self.name, self.on, self.more))
        for one in (self.about, self.words, self.warning):
            lines.addWidget(one)
        self.start = Button("Run", lambda: app.run_skill(self._kept(), {}, f"Run {self._kept().skill.name}", True), "Run")
        self.approve = _by_hand("Approve", self._approve, "Approve", color=lambda: WARNING)
        self.trial = Button("Try", self._try, "Try", hint="Shows what it would do now, without doing it")
        self.change = Button("Change", lambda: self._begin(self._kept().skill, self._chosen), "Change")
        buttons = QHBoxLayout()
        buttons.setSpacing(8)
        for one in (self.start, self.approve, self.trial, self.change):
            buttons.addWidget(one)
        buttons.addStretch()
        lines.addLayout(buttons)

        self.editor = Glass(18)
        lines = column(self.editor, 10, (14, 12, 14, 14))
        self.title = _line("", "Name", "Name", lambda words: setattr(self.draft, "name", words))
        self.title.setMaximumWidth(220)
        self.turn = Button("As text", self._turn_over, "As text", color=_QUIET)
        top = QHBoxLayout()
        top.addWidget(self.title)
        top.addStretch()
        top.addWidget(self.turn)
        lines.addLayout(top)
        self.phrases = _line("", "Phrases that start it, with commas between", "Phrases that start it",
                             lambda words: setattr(self.draft, "phrases", [one.strip() for one in words.split(",") if one.strip()]))
        self.also, self.never = text("", FAINT), Button("Remove the times and events", self._never, "Remove", color=_QUIET)
        steps = QWidget()
        steps.setObjectName("clear")
        self.steps = column(steps, 7, (0, 0, 6, 0))
        as_list = QWidget()
        inside = column(as_list, 9)
        inside.addWidget(self.phrases)
        inside.addLayout(row(self.also, self.never))
        inside.addWidget(scrolling(steps), 1)
        inside.addWidget(Button("Add a step", self._add, "Add a step"))
        self.source = QPlainTextEdit()
        self.source.setAccessibleName("The skill as text")
        self.source.setStyleSheet("QPlainTextEdit { background: rgba(255,255,255,0.06); border: none; border-radius: 9px; padding: 6px; font-family: 'Cascadia Mono', Consolas, monospace; font-size: 11.5px; }")
        self.pages = QStackedWidget()
        self.pages.addWidget(as_list)
        self.pages.addWidget(self.source)
        lines.addWidget(self.pages, 1)
        self.problem = text("", f"font-size: 11.5px; color: {WARNING.name()};", wrap=True)
        lines.addWidget(self.problem)
        lines.addLayout(row(text("Saving approves these steps.", FAINT), Button("Cancel", self._close, "Cancel", color=_QUIET), _by_hand("Save and approve", self._save, "Save and approve")))

        self.workspaces = WorkspaceList()
        inside, middle = QWidget(), QHBoxLayout(self)
        inside.setMaximumWidth(560)
        page = column(inside, 12, (0, 10, 0, 14))
        for one, stretch in ((self.tools, 0), (self.nothing, 1), (self.list, 1), (self.card, 0), (self.editor, 1), (self.workspaces, 0)):
            page.addWidget(one, stretch)
        middle.setContentsMargins(0, 0, 0, 0)
        middle.addStretch(1)
        middle.addWidget(inside, 100)
        middle.addStretch(1)
        app.state.changed.connect(self._refresh)

    def showEvent(self, event):
        self._shown = None
        self._refresh()

    def _kept(self):
        return next((one for one in self.app.state.skills if one.id == self._chosen), None)

    def _refresh(self):
        skills = self.app.state.skills
        if not self.isVisible() or self._shown is skills:
            return
        self._shown = skills
        if len(skills) == 1 and not self._chosen:
            self._chosen = skills[0].id
        self._show()

    def _show(self):
        skills, kept, is_editing = self.app.state.skills, self._kept(), self.draft is not None
        self.tools.setVisible(not is_editing)
        self.editor.setVisible(is_editing)
        self.workspaces.setVisible(not is_editing)
        self.nothing.setVisible(not skills and not is_editing)
        self.list.setVisible(bool(skills) and not is_editing)
        self.card.setVisible(bool(kept) and not is_editing)
        empty(self.lines)
        for one in skills:
            state = ("Waits for your approval" if not one.is_approved else "Switched off" if not one.is_on else skill.capital(one.skill.starts[0]) if one.skill.starts else f"Say “run {one.skill.name}”")
            self.lines.addWidget(TalkRow(one.skill.name, state, one.id == self._chosen, lambda id=one.id: self._choose(id)))
        self.lines.addStretch()
        if not kept:
            return
        self.name.setText(kept.skill.name)
        self.about.setText(kept.skill.about)
        self.about.setVisible(bool(kept.skill.about))
        self.on.setVisible(kept.is_approved)
        self.on.setChecked(kept.is_on)
        self.words.setPlainText("Nothing was done. This is what it would do now:\n" + worker.rehearsal(kept.skill) if self._is_trial else kept.skill.words)
        self.trial.change(words="Steps" if self._is_trial else "Try")
        self.start.setVisible(kept.is_ready)
        self.approve.setVisible(not kept.is_approved)
        self.warning.setVisible(not kept.is_approved)
        self.warning.setText("This came from a file. Anyone could have written it, so read every step before you approve it." if kept.origin == "imported" else "It has changed since you approved it.")
        self._read = kept  # exactly what is on screen

    def _choose(self, id):
        self._chosen, self._is_trial = None if self._chosen == id else id, False
        self._show()

    def _try(self):
        self._is_trial = not self._is_trial
        self._show()

    def _approve(self):
        if forge.approve(self._read):
            activity.add("Settings", "Approved a skill", self._read.skill.name)

    def _menu(self):
        kept, menu = self._kept(), QMenu(self)
        menu.setStyleSheet(_MENU)
        menu.addAction("Export…", lambda: self._take_along(kept.skill))
        if past := forge.versions(kept.id):
            before = menu.addMenu("Earlier versions")
            before.setStyleSheet(_MENU)
            for at, old in past:
                before.addAction(when(at), lambda old=old: self._begin(old, kept.id))
        menu.addSeparator()
        menu.addAction("Delete…", lambda: self._delete(kept))
        menu.exec(self.more.mapToGlobal(self.more.rect().bottomLeft()))

    def _delete(self, kept):
        if confirmed(self, f"Delete “{kept.skill.name}”?", "Its earlier versions go as well. This can't be undone.", "Delete"):
            self._chosen = None
            forge.delete(kept.id)

    # Changing

    def _begin(self, one, id):
        self.draft, self._original = copy.deepcopy(one), id
        self.pages.setCurrentIndex(0)
        self._fill()
        self._show()

    def _close(self):
        self.draft = None
        self._show()

    def _fill(self, problem=""):
        """The list of steps, as the draft is now."""
        draft, is_text = self.draft, self.pages.currentIndex() == 1
        self.title.setText(draft.name)
        self.title.setVisible(not is_text)
        self.turn.change(words="As a list" if is_text else "As text")
        self.phrases.setText(", ".join(draft.phrases))
        others = [one.words for one in (draft.schedule, draft.event) if one]
        self.also.setText("Also " + " and ".join(others) if others else "")
        self.never.setVisible(bool(others))
        self.problem.setText(problem)
        self.problem.setVisible(bool(problem))
        empty(self.steps)
        for i, step in enumerate(draft.steps):
            self.steps.addWidget(self._row(i, step))
        self.steps.addStretch()

    def _row(self, i, step):
        holder, kind = QWidget(), QComboBox()
        lines, line = column(holder, 3), QHBoxLayout()
        line.setSpacing(6)
        number = text(str(i + 1), FAINT)
        number.setFixedWidth(18)
        kind.setAccessibleName(f"What step {i + 1} does")
        kind.setStyleSheet("QComboBox { background: #232c3a; border: none; border-radius: 8px; padding: 6px 10px; } QComboBox QAbstractItemView { background: #11161f; }")
        for act, title in skill.ACTS.items():
            kind.addItem(title, act)
        kind.setCurrentIndex(list(skill.ACTS).index(step.act))

        def changed(_):
            step.act = kind.currentData()
            what.setPlaceholderText(_HINTS[step.act])
            to.setVisible(step.act in ("move", "copy"))
            if step.act not in ("move", "copy"):  # what is out of sight doesn't stay
                to.clear()
                step.to = ""
            if step.act != "use":
                step.values = {}
        kind.currentIndexChanged.connect(changed)
        what = _line(step.text, _HINTS[step.act], f"Step {i + 1}", lambda words: setattr(step, "text", words))
        to = _line(step.to, "To folder", "Folder to put them in", lambda words: setattr(step, "to", words))
        up = Button(f"Move step {i + 1} up", lambda: self._swap(i), icon="up", look="plain", size=(22, 24), color=_QUIET)
        gone = Button(f"Remove step {i + 1}", lambda: self._remove(i), icon="cross", look="plain", size=(22, 24), color=_QUIET)
        up.setEnabled(i > 0)
        gone.setEnabled(len(self.draft.steps) > 1)
        for one, stretch in ((number, 0), (kind, 0), (what, 3), (to, 1), (up, 0), (gone, 0)):
            line.addWidget(one, stretch)
        lines.addLayout(line)
        to.setVisible(step.act in ("move", "copy"))
        if step.more:
            more = text(step.more, "font-size: 11px; color: rgba(255,255,255,0.55); padding-left: 24px;", wrap=True)
            more.setToolTip("Change this under “As text”")
            lines.addWidget(more)
        return holder

    def _swap(self, i):
        steps = self.draft.steps
        steps[i - 1], steps[i] = steps[i], steps[i - 1]
        self._fill()

    def _remove(self, i):
        del self.draft.steps[i]
        self._fill()

    def _add(self):
        self.draft.steps.append(skill.Step("do", ""))
        self._fill()

    def _never(self):
        self.draft.schedule = self.draft.event = None
        self._fill()

    def _from_text(self):
        try:
            self.draft = skill.read(self.source.toPlainText(), is_kept=True)
            return True
        except skill.Problem as problem:
            self._fill(str(problem))
            return False

    def _turn_over(self):
        if self.pages.currentIndex() == 0:
            self.source.setPlainText(self.draft.file)
            self.pages.setCurrentIndex(1)
        elif not self._from_text():
            return
        else:
            self.pages.setCurrentIndex(0)
        self._fill()

    def _save(self):
        if self.pages.currentIndex() == 1 and not self._from_text():
            return
        new, before = copy.deepcopy(self.draft), forge.by_id(self._original) if self._original else None
        new.name = new.name.strip()
        if not before or before.skill.name != new.name:
            new.id = skill.id_for(new.name)
        try:
            new = skill.read(new.body)  # the same check as for one from outside
        except skill.Problem as problem:
            return self._fill(str(problem))
        if new.id != self._original and forge.by_id(new.id):
            return self._fill("You have a skill with that name already.")
        if problem := teach.clash(new, self._original):
            return self._fill(problem)
        self.draft, was = None, self.draft
        self._chosen, self._is_trial = new.id, False
        if not forge.save(new, "you", True, self._original):
            self.draft = was
            self._show()
            return self._fill("It could not be saved.")
        activity.add("Settings", "Changed a skill", new.name)

    # Files

    def _take_along(self, one):
        file, _ = QFileDialog.getSaveFileName(self, "Export", f"{one.id}.json", "Skill (*.json)")
        if not file:
            return
        draft = Path(f"{file}.{uuid.uuid4().hex}.tmp")
        try:
            draft.write_text(one.file, "utf-8")
            os.replace(draft, file)
        except OSError:
            draft.unlink(missing_ok=True)
            told(self, "I couldn't save the file", "The folder may be read-only, or the disk full.")

    def _bring_in(self):
        file, _ = QFileDialog.getOpenFileName(self, "Import", "", "Skill (*.json *.md)")
        if file:
            self.bring_in(file)

    def bring_in(self, file):
        """It is kept, but can do nothing before the user has read and approved it."""
        try:
            with open(file, "rb") as source:
                new = teach.unpack(source.read(200_001))
        except (OSError, skill.Problem) as problem:
            return told(self, "I couldn't import that", str(problem) if isinstance(problem, skill.Problem) else "I couldn't read that file.")
        name, number = new.name, 1
        while forge.by_id(new.id):
            number += 1
            new.name = f"{name[:55]} {number}"
            new.id = skill.id_for(new.name)
        if teach.clash(new):
            new.phrases = []
        self._chosen, self._is_trial = new.id, False
        if forge.save(new, "imported", False):
            activity.add("Settings", "Imported a skill, not approved yet", new.name)

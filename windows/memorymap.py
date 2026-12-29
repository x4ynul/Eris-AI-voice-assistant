"""Everything it remembers, in 3D around Eris. Click a note to read it and see what it is linked to."""
import uuid
from dataclasses import replace
from datetime import date
from pathlib import Path
from PySide6.QtCore import QDate, QDateTime, QLocale, Qt
from PySide6.QtWidgets import QComboBox, QFileDialog, QHBoxLayout, QLineEdit, QMenu, QPlainTextEdit, QWidget
import activity, eventlist, memory, permissions, portable, projectsview, recall, settings
from brainview import COLORS, PERMISSION_COLOR, PERMISSIONS, BrainView, spot
from panels import FAINT, confirmed, told
from style import WARNING, Button, Elided, Glass, Segments, Switch, Words, accent, column, empty, heading, row, scrolling, text, white


class Editor(Glass):
    """Changes a note by hand."""
    def __init__(self, on_save, on_cancel, on_speak):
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
        self.heard = text("", "", wrap=True)
        self.heard.hide()
        inside.addWidget(self.heard)
        self.speak = Button("Speak", on_speak, "Speak", hint="Say what to remember. It goes into the text, and is kept once you press Save.")
        inside.addLayout(row("Private", self.private, self.speak, Button("Cancel", on_cancel, "Cancel", color=lambda: white(0.7)), Button("Save", on_save, "Save")))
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
        self.name.setPlaceholderText("Name" if note.key else "Name (optional)")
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
        from window import GrantList
        self.app, self._shown, self._note, self._kind, self._page = app, None, None, None, "map"
        self._grants, self.allowed, self._look = [], GrantList(app), None
        self.allowed.setMaximumWidth(540)
        self.graph = BrainView(self._read, self._choose_kind)
        self.nothing = text("Nothing to remember yet\n\nTell me something worth keeping, like “my dog is called Rex” or “the tax files are in Documents”.",
                            "font-size: 14px; color: rgba(255,255,255,0.7);", wrap=True)
        self.nothing.setAlignment(Qt.AlignmentFlag.AlignCenter)
        self.nothing.setContentsMargins(60, 0, 60, 0)
        # The search, the map or what has changed, and how much it knows of each kind.
        self.words = QLineEdit()
        self.words.setPlaceholderText("Search")
        self.words.setAccessibleName("Search the memory")
        self.words.setMaximumWidth(170)
        self.words.textChanged.connect(self._filter)
        self.words.returnPressed.connect(self._first)
        self.views = Segments("Memory view", [("map", "Map"), ("changes", "Changes"), ("timeline", "Timeline"), ("projects", "Projects")], "map", self._switch)
        self.views.setFixedWidth(285)
        self.add = Button("Add a memory", self._add, "+ Add", hint="Add a memory by typing or speaking")
        self.more = Button("More", self._menu, "•••", hint="Export, import or forget everything")
        self.tools, self.kinds = QWidget(), QHBoxLayout()
        lines, top = column(self.tools, 8, (12, 10, 12, 0)), QHBoxLayout()
        for line in (top, self.kinds):
            line.setSpacing(8)
            lines.addLayout(line)
        top.addStretch()
        for one in (self.words, self.views, self.add, self.more):
            top.addWidget(one)
        top.addStretch()
        self.past_lines = QWidget()
        self.past_lines.setMaximumWidth(560)
        self.past_inside = column(self.past_lines, 7, (12, 4, 12, 4))
        self.past = scrolling(self.past_lines)
        self.past_lines.setAutoFillBackground(False)  # setWidget() turns it on
        self.past.setAlignment(Qt.AlignmentFlag.AlignHCenter)
        self.events = eventlist.EventList(app, lambda id: self.graph.choose(id))
        self.projects = projectsview.ProjectsView(app, lambda id: self.graph.choose(id))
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
        self.editor = Editor(self._save, self._close_editor, self._speak)
        page = column(self, 12, (0, 0, 0, 14))
        page.addWidget(self.tools)
        for one in (self.graph, self.past, self.events, self.projects, self.nothing):
            page.addWidget(one, 1)
        for one in (self.card, self.allowed, self.editor):
            middle = QHBoxLayout()
            middle.addStretch(1)
            middle.addWidget(one, 100)
            middle.addStretch(1)
            page.addLayout(middle)
        for one in (self.card, self.allowed, self.past, self.events, self.projects, self.tools):
            one.hide()
        self.first = Button("Add a memory", self._add, "+ Add a memory")
        self.bring = Button("Import…", self._import, "Import…")
        for one in (self.first, self.bring):
            page.addWidget(one, 0, Qt.AlignmentFlag.AlignHCenter)
        app.state.changed.connect(self._refresh)
        app.state.changed.connect(self._show_heard)

    def showEvent(self, event):
        self.app.refresh_notes()

    def _refresh(self):
        notes, grants, look = self.app.state.notes, permissions.valid(), getattr(self.app.state, "timeline", None)
        if self.isVisible() and look and look is not self._look:
            self._shown = None
            self.views.buttons[3 if look.is_project else 2].setChecked(True)
            self.projects.show_project(look.project) if look.is_project else self.events.show_look(look)
        self._look = look
        if not self.isVisible() or self._shown == notes and self._grants == grants:
            return
        self._shown, self._grants, is_any = list(notes), grants, bool(notes or grants or look)
        self.tools.setVisible(is_any)
        self.nothing.setVisible(not is_any)
        self.bring.setVisible(not is_any)
        self.first.setVisible(not is_any)
        self.graph.show_notes(self._shown, grants)
        count = {kind: sum(n.kind == kind for n in notes) for kind in memory.KINDS}
        if not count.get(self._kind):
            self._kind = None
        empty(self.kinds)
        self.kinds.addStretch()
        for kind, title in memory.KINDS.items():
            if count[kind]:
                self.kinds.addWidget(Button(f"{title}, {count[kind]} notes", lambda kind=kind: self._choose_kind(kind), f"{title} {count[kind]}", color=lambda kind=kind: COLORS[kind] if self._kind in (None, kind) else white(0.5)))
        self.kinds.addWidget(Button(f"Permissions, {len(grants)}", self._show_permissions, f"Permissions {len(grants)}", color=lambda: PERMISSION_COLOR if not self._kind else white(0.5)))
        self.kinds.addStretch()
        self._filter()
        if self.editor.isHidden():  # otherwise what the user is writing would be gone
            self.graph.choose(self.graph.chosen if self.graph.chosen in self.graph.map.index else None)

    def _show_permissions(self):
        self._kind = None
        self.views.buttons[0].setChecked(True)
        self._switch("map")
        self.graph.choose(None if self.graph.chosen == PERMISSIONS else PERMISSIONS)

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
        self.graph.fitting, self.graph.kind = {n.id for n in notes} if words or self._kind else None, self._kind
        self.graph.update()
        self._show_view(notes)

    def _first(self):
        if first := next((n for n in self._shown or [] if self.graph.fitting is None or n.id in self.graph.fitting), None):
            self.graph.choose(first.id)

    def _switch(self, page):
        self._page = page
        self._filter()

    def _show_view(self, notes):
        """The map, or what was learned and what no longer holds, the latest first."""
        is_any = not self.tools.isHidden()
        for name, one in (("map", self.graph), ("changes", self.past), ("timeline", self.events), ("projects", self.projects)):
            one.setVisible(is_any and self._page == name)
        empty(self.past_inside)
        if self._page != "changes":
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
        one = next((grant for grant in self._grants if spot(grant) == self.graph.chosen), None)
        self.allowed.setVisible(bool(one) or self.graph.chosen == PERMISSIONS)
        self.allowed.only, self.allowed._seen = one, None
        self.allowed._refresh()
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
        self._show_heard()

    def _add(self):
        self.card.hide()
        self.allowed.hide()
        self.editor.show_note(memory.Note(""))
        self._show_heard()

    def _speak(self):
        note = self.editor.note

        def said(words):
            if self.editor.note is note and not self.editor.isHidden():  # not closed, and not another note by now
                self.editor.facts.setPlainText("\n".join(filter(None, [self.editor.facts.toPlainText(), words])))
        self.app.dictate(said)

    def _show_heard(self):
        """The orb is not in sight here."""
        if self.editor.isHidden():
            return
        state = self.app.state
        self.editor.speak.setEnabled(state.phase != "listening")
        self.editor.heard.setVisible(state.phase in ("listening", "speaking"))
        self.editor.heard.setText(state.caption or "Listening…")

    def _close_editor(self):
        self.editor.hide()
        self.card.setVisible(bool(self._note))

    def _save(self):
        new, old, problems = self.editor.changed(), self.editor.note, []
        if not old.key and not new.facts:
            return told(self, "There is nothing to remember yet", "Type or say it first.")
        activity.change_notes(f"Change {old.name}" if old.key else "Added by hand", lambda: problems.append(memory.edit(new, old) if new.facts else None if memory.remove(old) else "I couldn't change that note."))
        if problem := problems[0] if problems else "I can't open my notes at the moment.":
            return told(self, "I didn't save the note", problem)
        self.editor.hide()
        self.app.refresh_notes()
        notes = self.app.state.notes
        self.graph.choose(next((n.id for n in notes if n.key == old.key), None) if old.key else max(notes, key=lambda n: n.created or 0).id)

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

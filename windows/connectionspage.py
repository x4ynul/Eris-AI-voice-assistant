"""The settings page for the services and programs that Eris may use. What they say about themselves is shown as text, and nothing runs before the user has seen what it is.
The same as in Sources/ConnectionsPage.swift."""
import threading
from dataclasses import replace
from PySide6.QtCore import Qt
from PySide6.QtWidgets import QFileDialog, QHBoxLayout, QLineEdit, QWidget
import activity, connections, elements, log, permissions, service, settings, use
from panels import confirmed
from style import WARNING, Button, Segments, Switch, accent, column, empty, row, text
from window import SMALL, Card

WARN = f"font-size: 11px; color: {WARNING.name()};"


def _line(words, name, is_key=False):
    box = QLineEdit()
    box.setPlaceholderText(words)
    box.setAccessibleName(name)
    if is_key:
        box.setEchoMode(QLineEdit.EchoMode.Password)
    return box


def _switch(label, is_on, then):
    switch = Switch("", label)
    switch.setChecked(is_on)
    switch._move(float(is_on))
    switch.clicked.connect(then)  # not when the page itself sets it
    return switch


def _key_problem(key, needs_name=False):
    if needs_name:
        return "I don't know how to give this program a key. Remove it, and add it again with the name of the variable for the key."
    return "That doesn't look like a key." if key and not service.is_key(key) else "Windows couldn't keep it."


class ConnectionsPage(QWidget):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.opened, self.busy, self.problems = set(), set(), {}  # by the id of a connection
        lines = column(self, 12)
        self.list = column(spacing=12)
        lines.addLayout(self.list)
        lines.addWidget(NewConnection())
        from extensionscard import ExtensionsCard  # it needs window.py
        lines.addWidget(ExtensionsCard())
        use.on_change = self.refresh
        self._grants = permissions.valid()
        app.state.changed.connect(self._look_at_grants)
        self.refresh()

    def _look_at_grants(self):
        if (now := permissions.valid()) != self._grants:
            self._grants = now
            self.refresh()

    def refresh(self):
        empty(self.list)
        every = connections.all()
        if not every:
            card = Card()
            card.note(f"Nothing yet. A connection lets {settings.name()} use another service or program for you, such as your notes or your smart home, if it offers “MCP”.")
            self.list.addWidget(card)
        for one in every:
            self.list.addWidget(ConnectionCard(self, one))

    def tell(self, id, problem=""):
        self.problems[id] = problem
        self.refresh()

    def look(self, one):
        """Asks the server what it can do."""
        if one.id in self.busy:
            return
        self.busy.add(one.id)
        self.tell(one.id)

        def came(problem):
            self.busy.discard(one.id)
            if not problem:
                self.opened.add(one.id)
            self.tell(one.id, problem)

        def ask():
            try:
                problem = "" if connections.discover(one.id) else "It answers, but it has no tools."
            except connections.Problem as error:
                problem = str(error)
            except Exception as error:  # else it would seem to connect for ever
                log.add("a connection failed", type(error).__name__)
                problem = "That didn't work."
            self.app.post(lambda: came(problem))
        threading.Thread(target=ask, daemon=True).start()


class ConnectionCard(Card):
    """One connection. Opened, it shows what it can do."""
    def __init__(self, page, one):
        super().__init__()
        self.page, self.one, self.name = page, one, elements.clean(one.name, 60)
        is_approved, is_open, is_busy = connections.is_approved(one), one.id in page.opened, one.id in page.busy
        on = len([tool for tool in one.tools if tool.is_approved])
        status = ("Connecting…" if is_busy else "Waits for your OK" if not is_approved else "Off" if not one.is_on
                  else f"{on} of {len(one.tools)} tool{'' if len(one.tools) == 1 else 's'} on" if one.tools else "Not connected yet")
        top, words = QHBoxLayout(), column(spacing=2)
        words.addWidget(text(self.name, wrap=True))
        words.addWidget(text(status, SMALL if is_approved or is_busy else WARN))
        top.addLayout(words, 1)
        if is_approved:
            top.addWidget(Button(f"{'Show less of' if is_open else 'Show what is in'} {self.name}", self._open, "Less" if is_open else "More"))
            top.addWidget(_switch(f"Use {self.name}", one.is_on, self._turn))
        self.column.addLayout(top)
        if not is_approved:
            # Word for word what will happen, before anything does.
            shown = text(connections.words(one), "background: rgba(0,0,0,0.25); border-radius: 9px; padding: 9px;", wrap=True)
            shown.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
            self.column.addWidget(shown)
            self._buttons(Button(f"Allow {self.name} and connect", self._allow, "Allow and connect", color=lambda: WARNING), self._leaving())
        if problem := page.problems.get(one.id) or connections.health(one.id):
            self.column.addWidget(text(elements.clean(problem, 300), WARN, wrap=True))
        if is_open and is_approved:
            self._details()

    def _buttons(self, *buttons):
        line = QHBoxLayout()
        line.setSpacing(6)
        for button in buttons:
            line.addWidget(button)
        line.addStretch()
        self.column.addLayout(line)

    def _leaving(self):
        return Button(f"Remove {self.name}", self._remove, "Remove…")

    def _details(self):
        one = self.one
        if one.tools:
            self.note(f"The names and descriptions come from {self.name} itself. A tool is off until you switch it on, and again when it changes. "
                      "I ask before each use and show what is sent, unless you allowed that tool for longer.")
        for tool in one.tools:
            self._tool(tool)
        self.note(connections.words(one) + ("\nWhile it runs, other programs on this PC can read its key." if one.key_name else ""))
        self.key, has_key = _line("", f"Key for {self.name}", is_key=True), connections.has_key(one.id)
        self.key.setPlaceholderText("A key is saved" if has_key else "Key, if it needs one")
        self.key.returnPressed.connect(self._save)
        line = QHBoxLayout()
        line.addWidget(self.key, 1)
        save, leave = Button("Save the key", self._save, "Save"), Button("Remove the key", lambda: self._set(None), "Remove key")

        def typed(words):
            save.setVisible(bool(words))
            leave.setVisible(has_key and not words)
        for button in (save, leave):
            line.addWidget(button)
        typed("")
        self.key.textChanged.connect(typed)
        self.column.addLayout(line)
        self._buttons(*([Button(f"Look again at what {self.name} can do", lambda: self.page.look(one), "Look again")] if one.is_on else []),
                      *([Button("Switch all tools on", self._all_on, "All on")] if any(not tool.is_approved for tool in one.tools) else []), self._leaving())

    def _tool(self, tool):
        """One tool, with what the user allowed for it."""
        name, title = elements.clean(tool.name, 128), elements.clean(tool.title or tool.name, 80)
        grant = next((grant for grant in permissions.valid() if grant.kind == "tool" and grant.place == use.place(use.Offer(self.one, tool))), None)
        line, words = QHBoxLayout(), column(spacing=2)
        words.addWidget(text(title, wrap=True))
        for more in (name if title != name else "", elements.clean(tool.about, 200)):
            if more:
                words.addWidget(text(more, SMALL, wrap=True))
        if tool.is_approved:
            state = QHBoxLayout()
            state.addWidget(text(grant.end if grant else "Asks each time", f"font-size: 11px; color: {accent().name()};"))
            if grant:
                state.addWidget(Button(f"Take back: {grant.title}", lambda: self._take_back(grant), "Take back"))
            state.addStretch()
            words.addLayout(state)
        line.addLayout(words, 1)
        line.addWidget(_switch(title, tool.is_approved, lambda on: self.page.tell(self.one.id, "" if connections.approve_tool(self.one.id, tool, on) else "That tool has changed meanwhile. Look at it again.")),
                       0, Qt.AlignmentFlag.AlignTop)
        self.column.addLayout(line)

    def _open(self):
        self.page.opened ^= {self.one.id}
        self.page.refresh()

    def _allow(self):
        if not connections.approve(self.one):
            return self.page.tell(self.one.id, "It has changed meanwhile. Look at it again.")
        activity.add("Settings", "Allowed a connection", self.name)
        self.page.look(self.one)

    def _turn(self, on):
        self.page.tell(self.one.id, connections.save(replace(self.one, is_on=on)) or "")

    def _all_on(self):
        for tool in [tool for tool in self.one.tools if not tool.is_approved]:
            connections.approve_tool(self.one.id, tool)
        self.page.tell(self.one.id)

    def _take_back(self, grant):
        worked = permissions.take_back(grant)
        activity.add("Settings", "Took back a permission", grant.title)
        self.page.tell(self.one.id, "" if worked else "This permission is over for now, but it may be back after a restart.")

    def _save(self):
        if key := self.key.text().strip():
            self._set(key)

    def _set(self, key):
        worked = connections.set_key(self.one.id, key)
        self.page.tell(self.one.id, "" if worked else _key_problem(key, isinstance(self.one.kind, connections.Program) and not self.one.key_name))

    def _remove(self):
        if confirmed(self.window(), f"Remove {self.name}?", "Its key and its own folder on this PC go, too. This can't be undone.", "Remove"):
            connections.remove(self.one.id)
            activity.add("Settings", "Removed a connection", self.name)
            self.page.tell(self.one.id, "I couldn't remove all of it." if connections.find(self.one.id) else "")


class NewConnection(Card):
    """Adds one. Nothing starts here: it waits in the list until the user has read what it does."""
    def __init__(self):
        super().__init__()
        self.is_program, self.folder = False, ""
        self.column.addWidget(text("Add a connection"))
        self.column.addWidget(Segments("Kind of connection", [(False, "Address"), (True, "Program on this PC")], False, self._choose))
        self.name, self.address = _line("Name, such as Notion", "Name"), _line("https://mcp.example.com/mcp", "Address")
        self.command, self.key_name = _line("Command: C:\\path\\to\\notes-mcp.exe --read", "Command"), _line("Variable for its key: NOTION_TOKEN", "Variable for the key")
        self.key = _line("Key, if it needs one", "Key", is_key=True)
        self.place, self.network = text("", SMALL, wrap=True), Switch("", "May use the internet")
        self.folders, self.internet = QWidget(), QWidget()
        self.folders.setLayout(row(self.place, Button("Choose a folder it may use", self._pick, "Folder…")))
        self.internet.setLayout(row("May use the internet", self.network))
        for each in (self.folders, self.internet):
            each.layout().setContentsMargins(0, 0, 0, 0)
        for each in (self.name, self.address, self.command, self.folders, self.internet, self.key_name, self.key):
            self.column.addWidget(each)
        self.problem = text("", WARN, wrap=True)
        self.column.addWidget(self.problem)
        self.column.addWidget(Button("Add the connection", self._add, "Add"), 0, Qt.AlignmentFlag.AlignLeft)
        self.hint = self.note("")
        self.key_name.textChanged.connect(self._show)
        self._show()

    def _choose(self, is_program):
        self.is_program = is_program
        self._show()

    def _show(self, *_):
        self.address.setVisible(not self.is_program)
        for each in (self.command, self.folders, self.internet, self.key_name):
            each.setVisible(self.is_program)
        self.key.setVisible(not self.is_program or bool(self.key_name.text()))
        self.place.setText(self.folder or "It sees only a folder of its own")
        self.problem.setVisible(bool(self.problem.text()))
        self.hint.setText("Nothing starts yet: first you see word for word what it does. " + (
            "I don't download or install programs. It runs in a box, apart from your files. While it runs, other programs on this PC can read its key." if self.is_program
            else "Windows seals the key, and it only goes to this address. Services where you have to sign in with a browser don't work yet."))

    def _pick(self):
        self.folder = QFileDialog.getExistingDirectory(self.window(), "Choose a folder it may use")  # none if cancelled
        self._show()

    def _tell(self, problem):
        self.problem.setText(problem)
        self._show()

    def _add(self):
        words, key = use.split(self.command.text()), self.key.text().strip()
        if self.is_program and words is None:
            return self._tell("A quotation mark in the command has no partner.")
        words = words or [""]
        kind = connections.Program(words[0], words[1:], self.folder) if self.is_program else connections.Address(self.address.text().strip())
        new = connections.Connection(self.name.text().strip(), kind, may_use_network=self.is_program and self.network.isChecked(), key_name=self.key_name.text().strip() if self.is_program else "")
        if problem := connections.save(new):
            return self._tell(problem)
        if key and (new.key_name or not self.is_program) and not connections.set_key(new.id, key):
            connections.remove(new.id)
            return self._tell(_key_problem(key))
        for each in (self.name, self.address, self.command, self.key_name, self.key):
            each.clear()
        self.folder = ""
        self.network.setChecked(False)
        self._tell("")

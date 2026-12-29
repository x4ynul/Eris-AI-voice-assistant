"""The saved workspaces, below the skills. The same as in Sources/WorkspacesView.swift."""
from PySide6.QtCore import Qt
from PySide6.QtWidgets import QFileDialog, QHBoxLayout, QLineEdit, QMenu, QWidget
import activity, memory, skill, workspaces
from panels import FAINT, TalkRow, confirmed
from style import WARNING, Button, column, empty, heading, scrolling, text, white


class WorkspaceList(QWidget):
    def __init__(self):
        super().__init__()
        self._chosen = None
        lines = column(self, 7)
        lines.addWidget(heading("Workspaces"))
        self.hint = text("Say “save this as my podcast setup”, and I keep which apps are open and where their windows are. “Open my podcast setup” brings them back.", FAINT, wrap=True)
        inside = QWidget()
        inside.setObjectName("clear")
        self.lines = column(inside, 7, (0, 0, 6, 0))
        self.list = scrolling(inside)
        self.list.setMaximumHeight(140)
        self.apps = text("", FAINT, wrap=True)
        self.name = QLineEdit()
        self.name.setAccessibleName("Name")
        self.name.setMaximumWidth(200)
        self.name.returnPressed.connect(self._rename)
        quiet = lambda: white(0.7)
        self.before = Button("Version before", lambda: self._tell(workspaces.go_back(self._item(), "Settings")), "Version before", color=quiet, hint="Goes back to how it was before you replaced it")
        self.tools = QWidget()
        buttons = QHBoxLayout(self.tools)
        buttons.setContentsMargins(0, 0, 0, 0)
        buttons.setSpacing(8)
        for one in (self.name, Button("Open the workspace", self._open, "Open"), Button("Rename", self._rename, "Rename"), self.before, Button("Delete the workspace", self._delete, "Delete…", color=quiet)):
            buttons.addWidget(one)
        buttons.addStretch()
        self.belongs = QWidget()
        buttons = QHBoxLayout(self.belongs)
        buttons.setContentsMargins(0, 0, 0, 0)
        buttons.setSpacing(8)
        self.folders = Button("Folders", self._folders, "Folders…", color=quiet, hint="Folders that open with it")
        self.project = Button("Project", self._projects, "Project…", color=quiet, hint="The project it belongs to")
        buttons.addWidget(self.folders)
        buttons.addWidget(self.project)
        buttons.addStretch()
        self.news = text("", f"font-size: 11px; color: {WARNING.name()};", wrap=True)
        self.news.setTextInteractionFlags(Qt.TextInteractionFlag.NoTextInteraction)
        for one in (self.hint, self.list, self.apps, self.tools, self.belongs, self.news):
            lines.addWidget(one)
        self.news.hide()
        workspaces.on_change = self.refresh

    def showEvent(self, event):
        self.refresh()

    def _item(self):
        return next((item for item in workspaces.everything() if item.id == self._chosen), None)

    def refresh(self):
        if not self.isVisible():
            return
        items, item = workspaces.everything(), self._item()
        self.hint.setVisible(not items)
        self.list.setVisible(bool(items))
        self.list.setFixedHeight(min(140, 49 * len(items)))
        for one in (self.apps, self.tools, self.belongs):
            one.setVisible(bool(item))
        empty(self.lines)
        for one in items:
            self.lines.addWidget(TalkRow(one.name, skill.capital(workspaces.words(one)), one is item or one.id == self._chosen, lambda id=one.id: self._choose(id)))
        self.lines.addStretch()
        if item:
            self.apps.setText(skill.capital(workspaces.words(item)) + ".")
            self.name.setText(item.name)
            self.before.setVisible(bool((workspaces.content(item) or {}).get("before") is not None))

    def _choose(self, id):
        self._chosen = None if self._chosen == id else id
        self._tell(None)
        self.refresh()

    def _tell(self, news):
        self.news.setText(news or "")
        self.news.setVisible(bool(news))

    def _menu(self, button, lines):
        menu = QMenu(self)
        menu.setStyleSheet("QMenu { background: #11161f; border: 1px solid #2a3442; padding: 4px; } QMenu::item { padding: 6px 18px; } QMenu::item:selected { background: #232c3a; }")
        for words, action in lines:
            menu.addAction(words.replace("&", "&&"), action)
        menu.exec(button.mapToGlobal(button.rect().bottomLeft()))

    def _folders(self):
        item = self._item()
        now = (workspaces.content(item) or {}).get("folders", ())
        self._menu(self.folders, [("Add…", self._add)] + [(f"Take out {folder}", lambda folder=folder: self._tell(workspaces.drop(folder, item, "Settings"))) for folder in now])

    def _add(self):
        if folder := QFileDialog.getExistingDirectory(self, "Folder"):
            self.add(folder)

    def add(self, folder):
        path, problem = workspaces.folder_at(folder)
        self._tell(workspaces.add(path, self._item(), "Settings") if path else problem)

    def _projects(self):
        item, put = self._item(), lambda name: self._tell(workspaces.put(self._item(), name, "Settings"))
        lines = [(note.name, lambda name=note.name: put(name)) for note in workspaces.projects() if not note.is_private]
        if not lines and not item.project:
            return self._tell("There is no project in my memory yet.")
        self._menu(self.project, lines + ([("No project", lambda: put(""))] if item.project else []))

    def _open(self):
        said, is_spoken = workspaces.start(self._item())
        activity.add("Settings", "Opened a workspace", said, level=1)
        self._tell(said if is_spoken else None)

    def _rename(self):
        item, name = self._item(), skill.capital(memory.clean(self.name.text()))
        if name != item.name:
            self._tell(workspaces.rename(item, name, "Settings"))

    def _delete(self):
        item = self._item()
        if confirmed(self, f"Delete “{item.name}”?", "Your apps stay as they are. This can't be undone.", "Delete") and workspaces.remove(item, "Settings"):
            self._chosen = None
            self.refresh()

"""The command centre: the orb, with the conversation and the settings sliding in from the sides."""
import os, re, subprocess, sys, threading, time
from pathlib import Path
from PySide6.QtCore import QEvent, QPointF, QRectF, Qt, QTimer
from PySide6.QtGui import QColor, QGuiApplication, QKeySequence, QPen, QShortcut
from PySide6.QtWidgets import (QAbstractButton, QButtonGroup, QColorDialog, QFileDialog, QFrame, QHBoxLayout, QLabel, QLineEdit, QMainWindow, QMenu,
                               QSizePolicy, QWidget)
import activity, compare, fileindex, find, health, helping, manner, memory, moments, palette, permissions, privacy, routing, service, settings, updates, voices, wakeword, workspaces
import provider as ai
from memorymap import MemoryView
from paletteview import PaletteView
from panels import ActivityView, TalkList, UsageMeter, confirmed
from skillsview import SkillsView
from orb import PRESETS, Caption, Orb, phase_color, tint
import style
from style import (WARNING, Backdrop, Button, Drawer, Elided, Glass, Segments, Slider, Spinner, Switch, Words, accent, column, dress, empty, faded, field, heading,
                   painter_for, row, scrolling, sheet, text, white)

SMALL = "font-size: 11px; color: rgba(255,255,255,0.6);"


class Status(QWidget):
    """Says whether an AI is ready, and opens PowerShell on the one command that is missing if not."""
    def __init__(self, post):
        super().__init__()
        self._post, self._asked = post, 0
        self._row = QHBoxLayout(self)
        self._row.setContentsMargins(0, 0, 0, 0)
        self._timer = QTimer(self, interval=4000, timeout=self._look)  # the user may be finishing it in PowerShell
        self.check()

    def check(self):
        self._show(text("Checking…", "color: rgba(255,255,255,0.6);"))
        self._look()

    def _look(self):
        self._timer.stop()
        self._asked += 1
        asked, provider = self._asked, settings.get("provider")
        def work():
            step = ai.missing(provider)
            self._post(lambda: self._answer(asked, step))
        threading.Thread(target=work, daemon=True).start()

    def _answer(self, asked, step):
        try:
            if asked != self._asked:
                return
            if step and not step[1]:  # the settings are the place for it
                self._show(text(health.title(step[0], settings.get("provider")), f"font-size: 11px; color: {WARNING.name()};"))
                self._timer.start(15000)
            elif step:
                self._show(Button("Set up", lambda: run_in_powershell(step[1]), health.FIXES[step[0]], color=lambda: WARNING, hint=step[1]))
                self._timer.start(4000)
            else:
                ready = text("✓ Ready")
                ready.setObjectName("ready")
                self._show(ready)
        except RuntimeError:
            pass  # the window changed meanwhile

    def _show(self, widget):
        empty(self._row)
        self._row.addWidget(widget)


def run_in_powershell(step):
    subprocess.Popen(["powershell", "-NoExit", "-ExecutionPolicy", "Bypass", "-Command", step],
                     cwd=Path.home(),  # a window that stays open in the app's folder would block an update
                     creationflags=getattr(subprocess, "CREATE_NEW_CONSOLE", 0))


# Settings

class Card(QFrame):
    """A group of related settings."""
    def __init__(self):
        super().__init__()
        self.setObjectName("card")
        dress(self, "#card { background: rgba(255,255,255,0.04); border-radius: 16px; }")
        self.column = column(self, 12, (13, 13, 13, 13))

    def row(self, words, *controls):
        self.column.addLayout(row(words, *controls))

    def stack(self, words, control):
        self.column.addWidget(text(words))
        self.column.addWidget(control)

    def note(self, words):
        label = text(words, SMALL, wrap=True)
        self.column.addWidget(label)
        return label

    def slider(self, words, key, low, high, step, form, then=lambda: None, moving=lambda: None):
        value = text(form(settings.get(key)))
        value.setObjectName("value")
        slider = Slider(words)
        slider.setRange(0, round((high - low) / step))
        slider.setValue(round((settings.get(key) - low) / step))
        def moved(position):
            number = round(low + position * step, 2)
            value.setText(form(number))
            settings.put(key, float(number))
            moving()
        slider.valueChanged.connect(moved)
        slider.sliderReleased.connect(then)
        self.row(words, value)
        self.column.addWidget(slider)
        return slider


MENU = ("QMenu { background: #11161f; border: 1px solid #2a3442; padding: 4px; } QMenu::item { padding: 6px 18px; } QMenu::item:selected { background: #232c3a; }")


def choose(button, options, then):
    """A menu under a button. options: [(value, words)]"""
    menu = QMenu(button)
    dress(menu, MENU)
    for value, words in options:
        menu.addAction(words.replace("&", "&&"), lambda value=value: then(value))
    menu.exec(button.mapToGlobal(button.rect().bottomLeft()))


class RolePicker(Button):
    """Who does one kind of work."""
    def __init__(self, role, title):
        super().__init__(f"Who does {title.lower()}", self._open, "Usual AI ▾")
        self._role = role
        self._pick(settings.get(role))

    def _pick(self, provider):
        if provider != settings.get(self._role):
            settings.put(self._role, provider)
        self.change(words=f"{ai.title(provider) if ai.is_set_up(provider) else 'Usual AI'} ▾")

    def _open(self):
        choose(self, [("", "Usual AI"), *((p, ai.title(p)) for p in ai.PROVIDERS if ai.is_set_up(p))], self._pick)


class ServiceFields(QWidget):
    """The address, model and key of the user's own AI service."""
    def __init__(self, changed):
        super().__init__()
        lines = column(self, 9)
        warn = f"font-size: 11px; color: {WARNING.name()};"
        lines.addWidget(field("serviceAddress", "localhost:1234", "Address", lambda: self._show()))
        self._wrong = text("This address won't do. On the internet it has to start with https://, and it can't hold a password or a question mark.", warn, wrap=True)
        lines.addWidget(self._wrong)
        self._model = field("customModel", "Name of the model", "Model", changed)
        across = QHBoxLayout()
        across.addWidget(self._model, 1)
        across.addWidget(Button("Choose a model", self._choose, "Choose ▾"))
        lines.addLayout(across)
        self._key = QLineEdit()
        self._key.setEchoMode(QLineEdit.EchoMode.Password)
        self._key.setAccessibleName("Key")
        self._key.returnPressed.connect(self._save)
        self._remove = Button("Remove the key", lambda: self._set(None), "Remove")
        across = QHBoxLayout()
        across.addWidget(self._key, 1)
        across.addWidget(Button("Save the key", self._save, "Save"))
        across.addWidget(self._remove)
        lines.addLayout(across)
        self._problem = text("", warn, wrap=True)
        lines.addWidget(self._problem)
        lines.addLayout(row("Price per million tokens, $", field("servicePriceIn", "read", "Price in dollars for reading", width=52), field("servicePriceOut", "written", "Price in dollars for writing", width=52)))
        self._hint = text("", SMALL, wrap=True)
        lines.addWidget(self._hint)
        self._changed = lambda: None  # not while it is being made
        self._show()
        self._changed = changed

    def _show(self, problem=""):
        self._wrong.setVisible(bool(settings.get("serviceAddress")) and not service.url())
        self._key.setPlaceholderText("A key is saved" if service.key() else "Key, if it needs one")
        self._remove.setVisible(bool(service.key()))
        self._problem.setText(problem)
        self._problem.setVisible(bool(problem))
        self._hint.setText("Works with services that offer OpenAI's “Responses”, such as LM Studio and OpenRouter. Windows seals the key, and it only goes to this address. "
                           + ("This one runs on this PC, so nothing leaves it unless you set it up that way." if service.is_here() else "What you say goes to whoever runs it."))
        self._changed()

    def _choose(self):
        choose(self._model, [(name, name) for name in service.models[:60]] or [("", "None found yet")], lambda name: name and self._model.setText(name))

    def _save(self):
        self._set(self._key.text().strip())

    def _set(self, key):
        worked = service.set_key(key) if key is None or key else True
        if worked:
            self._key.clear()
        self._show("" if worked else "Enter the address first." if not service.url() else "That doesn't look like a key." if not service.is_key(key or "") else "Windows couldn't seal the key.")


class CompareCard(Card):
    def __init__(self, post):
        super().__init__()
        self._compare = compare.Compare(post, self._show)
        self._button = Button("Compare your AIs", self._press, "Start")
        self.row("Compare your AIs", self._button)
        holder = QWidget()
        self._lines = column(holder, 6)
        self.column.addWidget(holder)
        self.note("Asks every AI that is ready the same six short questions, one after the other. That uses a little of each plan. Of what I know about you, only the name I call you is sent, and nothing is done on this PC. "
                  "The time is for a whole answer.")

    def _press(self):
        self._compare.stop() if self._compare.is_running else self._compare.start()
        self._show()

    def hideEvent(self, event):
        self._compare.stop()

    def _show(self):
        try:
            self._button.change(words="Stop" if self._compare.is_running else "Again" if self._compare.scores else "Start")
            empty(self._lines)
            for score in self._compare.scores:
                holder = QWidget()  # a layout alone would stay behind when the lines are drawn again
                holder.setLayout(row(score.title[:24], text(score.line(), "color: rgba(255,255,255,0.7);")))
                self._lines.addWidget(holder)
                if score.problem:
                    self._lines.addWidget(text(score.problem, f"font-size: 11px; color: {WARNING.name()};", wrap=True))
        except RuntimeError:
            self._compare.stop()  # the window changed meanwhile


class GrantList(Card):
    """What the user allowed for longer than once, each with a button to take it back."""
    def __init__(self, app):
        super().__init__()
        self.app, self._seen, self._failed = app, None, False
        self.only = None  # one permission, instead of all
        self.column.addWidget(text("Allowed for longer"))
        self.lines = column(spacing=11)
        self.column.addLayout(self.lines)
        self.hint = self.note("")
        app.state.changed.connect(self._refresh)
        self._timer = QTimer(self, interval=30000, timeout=self._refresh)  # one may end meanwhile
        self._refresh()

    def showEvent(self, event):
        self._refresh()
        self._timer.start()

    def hideEvent(self, event):
        self._timer.stop()

    def _refresh(self):
        grants = [one for one in permissions.valid() if self.only in (None, one)]
        if grants == self._seen:
            return
        self._seen = grants
        empty(self.lines)
        for grant in grants:
            line = QHBoxLayout()
            words = column(spacing=2)
            words.addWidget(text(grant.title, wrap=True))
            words.addWidget(text(grant.end, SMALL))
            line.addLayout(words, 1)
            line.addWidget(Button(f"Take back: {grant.title}", lambda grant=grant: self._take_back(grant), "Take back"), 0, Qt.AlignmentFlag.AlignTop)
            holder = QWidget()
            holder.setLayout(line)
            line.setContentsMargins(0, 0, 0, 0)
            self.lines.addWidget(holder)
        self.hint.setText(
            "This one is over for now, but could not be removed from the disk, so it may be back after a restart." if self._failed else
            "Everything else is still asked. Whatever is serious, such as deleting, installing or sending, is asked every time." if grants else
            f"Nothing. When {settings.name()} asks to change files in a folder, open a site, control an app, run a command or look something up in a connection, this window offers to allow it for longer.")

    def _take_back(self, grant):
        self._failed = not permissions.take_back(grant)
        self._seen = None
        self._refresh()
        activity.add("Settings", "Took back a permission", grant.title)


class ExcludedApps(Card):
    """Programs that the user doesn't want looked at or controlled."""
    def __init__(self):
        super().__init__()
        self.column.addWidget(text("Excluded apps"))
        self.lines = column(spacing=9)
        self.column.addLayout(self.lines)
        self.note(f"{settings.name()} doesn't look at these apps, read them or press anything in them, even if you ask. Opening them still works. Password managers are never looked at. "
                  "To add one, open it first.")
        self.add = Button("Exclude an app", self._choose, "Add…")
        self.column.addWidget(self.add, 0, Qt.AlignmentFlag.AlignLeft)
        self._refresh()

    def _refresh(self):
        empty(self.lines)
        for app in sorted(settings.get("excludedApps"), key=str.lower):
            holder = QWidget()
            holder.setLayout(row(app, Button(f"Remove {app}", lambda app=app: self._put([a for a in settings.get("excludedApps") if a != app]), "Remove")))
            self.lines.addWidget(holder)

    def _put(self, apps):
        settings.put("excludedApps", apps)
        self._refresh()

    def _choose(self):
        menu = QMenu(self)
        if sys.platform == "win32":
            import win
            running = {win.program_of(window) for window, process, *_ in win.windows() if process != os.getpid()} - {""}
            for app in sorted(running, key=str.lower):
                if not privacy.excluded(app):
                    menu.addAction(app, lambda app=app: self._put([*settings.get("excludedApps"), app]))
        if menu.isEmpty():
            menu.addAction("No other app is open").setEnabled(False)
        menu.exec(self.add.mapToGlobal(self.add.rect().bottomLeft()))


class IndexedFolders(Card):
    """The folders in which files can be found by their name and words."""
    def __init__(self, app):
        super().__init__()
        self._seen = None
        self.column.addWidget(text("File index"))
        self.lines = column(spacing=9)
        self.column.addLayout(self.lines)
        self.note(f"In the folders you choose here, {settings.name()} finds files by their name and by what they say. Names, dates and words of these files are kept in one file on this PC. "
                  "A file with a password or key in it is kept by its name only, and so is a PDF. It waits in Eco mode and on battery.")
        self.news = self.note("")
        self.delete = Button("Delete index", lambda: self._refresh(find.delete()), "Delete index")
        buttons = QHBoxLayout()
        buttons.addWidget(Button("Add a folder", self._choose, "Add…"))
        buttons.addWidget(self.delete)
        buttons.addStretch()
        self.column.addLayout(buttons)
        app.state.changed.connect(self._refresh)
        self._refresh()

    def _refresh(self, news=""):
        folders = fileindex.chosen()
        if news or folders != self._seen:
            self.news.setText(news or (find.status() if folders else ""))
        if folders == self._seen:
            return
        self._seen = folders
        empty(self.lines)
        self.delete.setVisible(bool(folders))
        for folder in folders:
            holder = QWidget()
            holder.setLayout(row(fileindex.title(folder), Button(f"Remove {fileindex.title(folder)}", lambda folder=folder: self._refresh(find.remove(folder)), "Remove")))
            self.lines.addWidget(holder)

    def _choose(self):
        if folder := QFileDialog.getExistingDirectory(self, "Index a folder"):
            folder = fileindex.index.real(folder)
            self._refresh(find.add(folder) if folder else find.NOT_THIS)


class VoicePicker(QWidget):
    """The menu, and a way to add and remove voices."""
    HINT = "Takes a .pt or .bin voice made for Kokoro. If its name starts with bf_ or bm_, it uses British pronunciation, otherwise American."

    def __init__(self, app):
        super().__init__()
        self.app = app
        lines = column(self, 10)
        self.choice = Button("Voice", self._choose)
        lines.addLayout(row("Voice", self.choice))
        lines.addWidget(text("Voices from other languages speak English with an accent and may sound off.", SMALL, wrap=True))
        self.add, self.remove = Button("Add voice", self._add, "Add voice…"), Button("Remove voice", self._remove, "Remove")
        buttons = QHBoxLayout()
        buttons.addWidget(self.add)
        buttons.addWidget(self.remove)
        buttons.addStretch()
        lines.addLayout(buttons)
        self.hint = text(self.HINT, SMALL, wrap=True)
        lines.addWidget(self.hint)
        self._show()

    def _show(self, problem=None):
        voice = voices.chosen()
        self.choice.change(words=f"{voices.title(voice)[:28]} ▾")
        self.choice.setAccessibleName(f"Voice: {voices.title(voice)}")
        self.remove.setVisible(voice.startswith("added:"))
        self.hint.setText(problem or self.HINT)
        dress(self.hint, f"font-size: 11px; color: {WARNING.name()};" if problem else SMALL)

    def _pick(self, voice):
        settings.put("voiceName", voice)
        self._show()
        self.app.preview_voice()

    def menu(self):
        menu, included, chosen = QMenu(self), voices.included(), voices.chosen()
        def fill(menu, ids):
            for voice in ids:
                action = menu.addAction(voices.title(voice).replace("&", "&&"), lambda voice=voice: self._pick(voice))
                action.setCheckable(True)
                action.setChecked(voice == chosen)
        for title, ids in [("Added by you", voices.added()), *((title, [v for v in included if v.startswith(start)]) for start, title in voices.GROUPS.items())]:
            if ids:
                menu.addAction(title).setEnabled(False)  # sections have no title in every style
                fill(menu, ids)
                menu.addSeparator()
        fill(menu.addMenu("Other languages"), [v for v in included if v[:2] not in voices.GROUPS])
        return menu

    def _choose(self):
        self.menu().exec(self.choice.mapToGlobal(self.choice.rect().bottomLeft()))

    def _add(self):
        file, _ = QFileDialog.getOpenFileName(self.window(), "Add a voice", "", "Voices for Kokoro (*.pt *.bin)")
        if file:
            self.add.setEnabled(False)
            voices.add(file, lambda voice, problem: self.app.post(lambda: self._added(voice, problem)))

    def _added(self, voice, problem):
        try:
            self.add.setEnabled(True)
            self._pick(voice) if voice else self._show(problem)
        except RuntimeError:
            pass  # the window changed meanwhile

    def _remove(self):
        voice = voices.chosen()
        if confirmed(self.window(), f"Remove “{voices.title(voice)}”?", "The file you added it from stays.", "Remove"):
            try:
                voices.remove(voice)
            except OSError:
                return self._show("The voice could not be removed.")
            settings.put("voiceName", "bf_lily")
            self._show()


class Swatch(QAbstractButton):
    def __init__(self, name, value, color):
        super().__init__()
        self.value, self.color = value, color
        self.setCheckable(True)
        self.setText(f"{name} orb colour")
        self.setAccessibleName(f"{name} orb colour")
        self.setToolTip(name)
        self.setFixedSize(24, 24)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)

    def paintEvent(self, event):
        p = painter_for(self)
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(self.color)
        p.drawEllipse(QPointF(12, 12), 7.5, 7.5)
        if self.isChecked() or self.hasFocus():
            p.setPen(QPen(white(1 if self.isChecked() else 0.5), 1.5))
            p.setBrush(Qt.BrushStyle.NoBrush)
            p.drawEllipse(QPointF(12, 12), 10.2, 10.2)


class PositionPad(QWidget):
    """A small screen with a dot for the orb."""
    DOT = 20

    def __init__(self, preview):
        super().__init__()
        self.preview = preview
        self.setFixedHeight(146)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setAccessibleName("Orb position. Use the arrow keys.")

    def place(self, x, y):
        settings.put("orbX", max(0.0, min(1.0, x)))
        settings.put("orbY", max(0.0, min(1.0, y)))
        self.update()
        self.preview()

    def _to(self, point):
        self.place((point.x() - self.DOT / 2) / (self.width() - self.DOT), 1 - (point.y() - self.DOT / 2) / (self.height() - self.DOT))

    def mousePressEvent(self, event):
        self._to(event.position())

    def mouseMoveEvent(self, event):
        self._to(event.position())

    def keyPressEvent(self, event):
        step = {Qt.Key.Key_Left: (-1, 0), Qt.Key.Key_Right: (1, 0), Qt.Key.Key_Up: (0, 1), Qt.Key.Key_Down: (0, -1)}.get(event.key())
        if not step:
            return super().keyPressEvent(event)
        self.place(settings.get("orbX") + step[0] * 0.02, settings.get("orbY") + step[1] * 0.02)

    def paintEvent(self, event):
        p, color = painter_for(self), phase_color("idle")
        p.setPen(QPen(white(0.45 if self.hasFocus() else 0.1), 1))
        p.setBrush(style.well())
        p.drawRoundedRect(QRectF(self.rect()).adjusted(0.5, 0.5, -0.5, -0.5), 12, 12)
        centre = QPointF(10 + settings.get("orbX") * (self.width() - 20), 10 + (1 - settings.get("orbY")) * (self.height() - 20))
        p.setPen(Qt.PenStyle.NoPen)
        for size, alpha in [(17, 0.12), (13.5, 0.22), (10, 1)]:
            p.setBrush(faded(color, alpha))
            p.drawEllipse(centre, size, size)


class SettingsPanel(Glass):
    PAGES = ["Voice", "Orb", "AI", "Listening", "Connections", "Privacy"]

    def __init__(self, app, centre):
        super().__init__()
        self.app = app
        outer = column(self, 14, (16, 16, 16, 12))
        outer.addWidget(heading("Settings"))
        from connectionspage import ConnectionsPage  # it needs this module
        pages = [self._voice(), self._orb(), self._ai(), self._listening(), self._page(ConnectionsPage(app)), self._privacy()]
        def show(index):
            centre.page = index
            for i, area in enumerate(pages):
                area.setVisible(i == index)
        self.tabs, self.areas = Segments("Settings page", list(enumerate(self.PAGES)), centre.page, show), pages
        outer.addWidget(self.tabs)
        for area in pages:
            outer.addWidget(area, 1)
        show(centre.page)

    def reveal(self, page, title):
        """Shows a setting by the name of its row, or its page if the row isn't there now."""
        index = self.PAGES.index(page)
        self.tabs.buttons[index].click()
        area, title = self.areas[index], {"Which AI": "AI"}.get(title, title)
        QTimer.singleShot(450, area, lambda: next((area.verticalScrollBar().setValue(part.mapTo(area.widget(), part.rect().topLeft()).y() - 16)  # once the panel is open
                                                   for part in area.widget().findChildren(QWidget) if part.isVisible() and title in (part.accessibleName(), isinstance(part, QLabel) and part.text())), None))

    def _page(self, *cards):
        inside = QWidget()
        inside.setObjectName("clear")
        lines = column(inside, 12)
        for card in cards:
            lines.addWidget(card)
        lines.addStretch()
        return scrolling(inside)

    def _choice(self, label, key, options, then=lambda: None):
        return Segments(label, options, settings.get(key), lambda value: (settings.put(key, value), then()))

    def _voice(self):
        names, power, sound, voice, app = Card(), Card(), Card(), Card(), self.app
        names.row("Name", field("assistantName", "Eris", "Name", self._renamed, 140))
        names.row("Calls you", field("userName", "Nothing", "Calls you", width=140))
        self.login = Switch("", "Start at login", self._start_at_login)
        names.row("Start at login", self.login)
        names.row("Look for updates", Switch("findUpdates", "Look for updates", lambda on: app.look_for_updates()))
        names.note(f"Version {updates.version()}, a preview for Windows. At every start and once a day, Eris asks GitHub whether there is a newer one.")
        self._read_login()
        def changed():
            explained.setText(settings.mode()["note"])
            app.keep_ready()
        self.modes = self._choice("Mode", "mode", [(mode, mode.capitalize()) for mode in settings.MODES], changed)
        power.stack("Mode", self.modes)
        explained = power.note(settings.mode()["note"])
        def sounds():
            own.setVisible(manner.now() == "own")
            about.setText(manner.note(settings.name()))
        sound.stack("Manner", self._choice("Manner", "manner", [(one, one.capitalize()) for one in manner.ALL], sounds))
        own = field("ownManner", "Like a calm radio host", "How it should sound")
        own.setMaxLength(manner.MOST)
        sound.column.addWidget(own)
        about = sound.note("")
        sounds()
        voice.column.addWidget(VoicePicker(app))
        voice.slider("Pace", "pace", 0.8, 1.3, 0.05, "{:.2f}×".format, app.preview_voice)
        from pronunciationcard import PronunciationCard  # it needs this module
        from helpcard import HelpRows  # it needs this module
        from likingcard import LikingCard  # it needs this module
        return self._page(names, power, sound, LikingCard(), voice, PronunciationCard(), HelpRows(app))

    def _read_login(self):
        self.login.blockSignals(True)
        self.login.setChecked(updates.starts_at_login())
        self.login._move(float(self.login.isChecked()))
        self.login.blockSignals(False)

    def _start_at_login(self, on):
        updates.start_at_login(on)
        self._read_login()  # Windows may not have accepted it

    def showEvent(self, event):
        self._read_login()  # it can also be changed in Task Manager

    def _orb(self):
        card, app = Card(), self.app
        card.slider("Size", "orbSize", 0.4, 1.25, 0.05, lambda v: f"{round(v * 100)}%", moving=app.preview_orb)
        swatches = [Swatch("Original", "", QColor(26, 128, 242)), *(Swatch(name, value, QColor(f"#{value}")) for name, value in PRESETS)]
        custom = Button("Custom orb colour", lambda: choose_custom(), "Custom…")
        group = QButtonGroup(card)
        def choose(value):
            settings.put("orbColor", value)
            app.window.restyle()
        for swatch in swatches:
            group.addButton(swatch)
            swatch.setChecked(swatch.value == settings.get("orbColor"))
            swatch.clicked.connect(lambda on=False, v=swatch.value: choose(v))
        def choose_custom():
            now = settings.get("orbColor")
            color = QColorDialog.getColor(QColor(f"#{now}") if tint(now) else accent(), self.window(), "Orb colour")
            if color.isValid():
                group.setExclusive(False)
                for swatch in swatches:
                    swatch.setChecked(False)
                group.setExclusive(True)
                choose(color.name()[1:].upper())
        card.stack("Appearance", self._choice("Appearance", "appearance", [("dark", "Dark"), ("light", "Light"), ("system", "As the system")], lambda: app.window.restyle()))
        card.row("Colour", custom)
        line = QHBoxLayout()
        for swatch in swatches:
            line.addWidget(swatch)
        line.addStretch()
        card.column.addLayout(line)
        pad = PositionPad(app.preview_orb)
        card.row("Position", Button("Reset position", lambda: pad.place(settings.DEFAULTS["orbX"], settings.DEFAULTS["orbY"]), "Reset"))
        card.column.addWidget(pad)
        card.note("Drag the dot or use the arrow keys. You can also drag the orb itself when it pops up.")
        return self._page(card)

    def _ai(self):
        brain, special, used, diary, notes, app = Card(), Card(), Card(), Card(), Card(), self.app
        status = Status(app.post)
        models = {
            "claude": self._choice("Model", "claudeModel", [("auto", "Auto"), ("haiku", "Haiku"), ("sonnet", "Sonnet"), ("opus", "Opus")]),
            "chatgpt": field("chatgptModel", "Automatic", "Model"),
            "local": field("localModel", settings.LOCAL_MODEL, "Model", lambda: recheck.start()),
            "custom": ServiceFields(lambda: recheck.start()),
        }
        recheck = QTimer(self, singleShot=True, interval=800, timeout=status.check)  # once the user has finished typing
        def show():
            for provider, control in models.items():
                control.setVisible(provider == settings.get("provider"))
            model_label.setVisible(settings.get("provider") != "custom")
            can_read = settings.get("provider") in ai.READS_DIARY
            routes.setVisible(settings.get("provider") == "claude")
            deep.setText("Bigger models and deeper thinking are slower and use more of your plan. For one big job, say “deep dive” in the request: "
                         + ("it gets the strongest model and helpers working side by side." if settings.get("provider") in ai.HAS_HELPERS else "it gets the most thinking this model can do."))
            reading.setText(f"{settings.name()} looks only when a request needs it, and changes nothing without asking. What it reads is sent to Claude. Later "
                            "actions in that conversation need your OK more often. It needs the classic Outlook app, with your accounts in it: the new Outlook "
                            "doesn't let other programs look in." if can_read else "This only works with Claude.")
            dress(reading, SMALL if can_read else f"font-size: 11px; color: {WARNING.name()};")
            meter.refresh()
            chosen = settings.get("provider")
            if settings.get("backup") == chosen:
                settings.put("backup", "")
            empty(others)
            others.addWidget(self._choice("If it can't answer", "backup", [("", "Any other"), ("none", "None"), *((p, ai.PROVIDERS[p][0]) for p in ai.PROVIDERS if p != chosen and ai.is_set_up(p))]))
        which = self._choice("AI", "provider", [(p, ai.PROVIDERS[p][0]) for p in ai.PROVIDERS], lambda: (show(), status.check()))
        brain.column.addWidget(which)
        brain.row("Status", status)
        model_label = text("Model")
        brain.column.addWidget(model_label)
        for control in models.values():
            brain.column.addWidget(control)
        routes = brain.note("Auto takes Haiku for simple commands and questions, Sonnet for most things, and Opus for big ones such as building or research. In a conversation it only "
                            "ever moves up. Opus uses much more of your plan.")
        brain.stack("Thinking", self._choice("Thinking", "effort", [("low", "Quick"), ("medium", "Medium"), ("high", "Deep")]))
        deep = brain.note("")
        brain.column.addWidget(text("If it can't answer"))
        holder = QWidget()
        others = column(holder, 0)
        brain.column.addWidget(holder)
        brain.note(f"Another AI may stand in, for example when your plan is used up. {settings.name()} asks you first, once in a conversation, because your words then go to "
                   "another company. A model on this PC needs no OK. Private things never go along.")
        meter = UsageMeter()
        used.column.addWidget(meter)
        for role, title in routing.ROLES.items():
            special.row(title, RolePicker(role, title))
        special.note("Give a kind of work to the AI that does it best. It stays for that conversation and hears what was said, but nothing private. Or say “ask ChatGPT what it thinks” at any time.")
        rivals = CompareCard(app.post)
        diary.row("Read my calendar", Switch("readCalendar", "Read my calendar"))
        diary.row("Read my email", Switch("readMail", "Read my email"))
        reading = diary.note("")
        notes.row("Remember things", Switch("remember", "Remember things"))
        notes.note("Keeps short notes on this PC about you, your projects and where things are. Only the ones that fit a request are sent to your AI.")
        notes.row("Keep private things here", Switch("keepPrivate", "Keep private things here"))
        notes.note(f"With Ollama and a model on this PC, private things are answered here. Without them, {settings.name()} asks before a private note is sent.")
        notes.row("Remind me of dates", Switch("remindDeadlines", "Remind me of dates"))
        notes.note("For events in my memory that have a date: at nine on the day before, and at nine on the day. It doesn't look in your calendar, and names nothing private.")
        if memory.folder().is_dir():
            notes.row("Old note files", Button("Show the old note files", self._show_files, "Show"))
            notes.note("Up to version 1.2.4, notes were files. They were copied into the new memory, and stay as a backup: changing them changes nothing, "
                       "and forgetting a note leaves its old file, which your AI can only read with your OK. Delete them whenever you like.")
        show()

        def suited():
            which.buttons[list(ai.PROVIDERS).index(settings.get("provider"))].setChecked(True)
            self.modes.buttons[list(settings.MODES).index(settings.get("mode"))].setChecked(True)
        from suitedcard import SuitedCard  # it needs this module
        return self._page(SuitedCard(app, suited), brain, special, used, rivals, diary, notes)

    def show_private(self):
        """It can also be switched by voice and from the menu."""
        self.private.blockSignals(True)
        self.private.setChecked(privacy.is_on)
        self.private._move(float(privacy.is_on))
        self.private.blockSignals(False)

    def _privacy(self):
        from backupcard import BackupCard  # it needs window.py
        session, saved, app = Card(), Card(), self.app
        self.private = Switch("", "Private session", app.set_private)
        self.show_private()
        session.row("Private session", self.private)
        session.note("A new conversation that leaves nothing on this PC: not in the saved conversations, the notes, the activity or the usage, and not in Claude's own files. "
                     "It ends when you switch it off or quit, and so do its timers and the work it still has running. Files you ask for stay. Your AI's service still gets what you say.")
        saved.row("Save conversations", Switch("saveTalks", "Save conversations"))
        saved.note("Keeps the last 200 on this PC. When you go on with one, only its last few messages are sent to your AI. After two quiet hours, your next "
                   "request starts a new one. Switching this off keeps what is already saved.")
        saved.column.addWidget(text("Keep conversations and activity"))
        holder = column()
        saved.column.addLayout(holder)
        def choose(days):
            gone, count = privacy.old(days)
            if not (gone or count) or confirmed(self.window(), f"Delete {len(gone)} older conversation{'' if len(gone) == 1 else 's'} and {count} older line{'' if count == 1 else 's'} of activity?",
                                                "This can't be undone.", "Delete"):
                settings.put("keepDays", days)
                privacy.apply()
            else:
                QTimer.singleShot(0, show)  # the choice goes back
        def show():
            empty(holder)
            holder.addWidget(Segments("Keep conversations and activity", privacy.DAYS, settings.get("keepDays"), choose))
        show()
        saved.note("Deleting a conversation also deletes the copy that Claude Code keeps. For conversations from before version 1.2.3 Eris doesn't know which one that is; "
                   "Claude Code removes those itself, normally after 30 days.")
        return self._page(session, saved, ExcludedApps(), IndexedFolders(app), GrantList(app), BackupCard(app))

    def _show_files(self):
        if sys.platform == "win32":
            os.startfile(memory.folder())

    def _listening(self):
        wake, talk, app = Card(), Card(), self.app
        self.wake_label = text("")
        teach = Button("Learn how my name sounds", app.teach_name, "Teach…")
        forget = Button("Forget the spellings it was taught", lambda: (settings.put("heardAs", []), forget.hide()), "Forget")
        forget.setVisible(bool(settings.heard_as()))
        extra = QWidget()
        lines = column(extra)
        self.short = text("This name is too short to listen for. Pick one with at least three letters.", f"font-size: 11px; color: {WARNING.name()};", wrap=True)
        lines.addWidget(self.short)
        lines.addLayout(row("Talk over it", Switch("interrupt", "Talk over it", lambda on: app.update_standby())))
        lines.addWidget(text("Say its name or “stop” while an answer is being spoken. Works best with headphones: with speakers it can hear itself.", SMALL, wrap=True))
        lines.addLayout(row("Not hearing it?", forget, teach))
        extra.setVisible(settings.get("wakeWord"))
        wake.row(self.wake_label, Switch("wakeWord", "Wake word", lambda on: (extra.setVisible(on), app.update_standby(), self._phrase_changed())))
        wake.column.addWidget(extra)
        silence = []
        talk.row("Keep talking", Switch("keepListening", "Keep the conversation going", lambda on: silence[0].setEnabled(on)))
        times = Card()
        dress(times, "background: transparent;")
        times.column.setContentsMargins(0, 0, 0, 0)
        times.hide()
        more = Button("Advanced", lambda: (times.setVisible(times.isHidden()), more.change(words="Show" if times.isHidden() else "Hide")), "Show")
        talk.row("Advanced", more)
        talk.column.addWidget(times)
        silence.append(times.slider("End after silence", "endSilence", 3, 15, 1, "{:.0f} s".format))
        silence[0].setEnabled(settings.get("keepListening"))
        times.slider("Wait after you speak", "pause", 0.8, 3, 0.1, "{:.1f} s".format)
        times.note("Shorter when your sentence sounds finished, longer when it stops on a word like “and”.")
        times.slider("Hold Ctrl for", "hold", 0.6, 3, 0.2, "{:.1f} s".format)
        quiet = Card()
        self.silent = Switch("silentMode", "Silent mode", lambda on: app.apply_silent())
        quiet.row("Silent mode", self.silent)
        quiet.row("Say", field("silentPhrase", "silent mode", "Phrase for silent mode", self._phrase_changed, 180))
        self.phrase_note = quiet.note("")
        self._name_wake()
        by_itself = Card()
        self.level_note = text("", SMALL, wrap=True)
        by_itself.stack("Speak up by itself", self._choice("Speak up by itself", "proactive", [("off", "Off"), ("important", "Important"), ("more", "More")], self._level_changed))
        by_itself.column.addWidget(self.level_note)
        self.brief_row = QWidget()
        lines = column(self.brief_row)
        before = Switch("", "Before an event", lambda on: moments.turn("meeting", on))
        before.setChecked("meeting" not in settings.get("mutedKinds"))
        lines.addLayout(row("Before an event", before))
        lines.addWidget(text("Ten minutes before, with its place. Aloud it doesn't name the event. This needs “Read my calendar”, under AI, and Outlook open.", SMALL, wrap=True))
        self.routine_row = QWidget()
        inner = column(self.routine_row)
        suggests = Switch("", "Suggest routines", lambda on: moments.turn("routine", on))
        suggests.setChecked("routine" not in settings.get("mutedKinds"))
        inner.addLayout(row("Suggest routines", suggests))
        inner.addWidget(text("When you start the same skill at about the same time on three days.", SMALL, wrap=True))
        lines.addWidget(self.routine_row)
        lines.addLayout(row("Briefing in the morning", Switch("briefMorning", "Briefing in the morning")))
        lines.addWidget(text("Once, when you first use Eris in a day, if Outlook is open. Aloud it only says how much there is.", SMALL, wrap=True))
        by_itself.column.addWidget(self.brief_row)
        self._level_changed()
        by_itself.row("Count email in a briefing", Switch("briefMail", "Count email in a briefing"))
        by_itself.note("Only how many are unread, and only if “Read my email” is on. Say “brief me” for a briefing at any time.")
        times_of_quiet = QWidget()
        lines = column(times_of_quiet)
        quiet_note = text("", SMALL, wrap=True)

        def quiet_changed():
            is_wrong = moments.minutes(settings.get("quietFrom")) is None or moments.minutes(settings.get("quietTo")) is None
            quiet_note.setText("Write the times like 22:00 and 07:00. Until then there are no quiet hours." if is_wrong else
                               "Then Eris doesn't speak by itself. Timers still ring, and what can't wait comes as a line on the screen. It can't see the focus mode of Windows.")
            dress(quiet_note, f"font-size: 11px; color: {WARNING.name()};" if is_wrong else SMALL)
        begin, end = field("quietFrom", "22:00", "Quiet hours begin", quiet_changed, 62), field("quietTo", "07:00", "Quiet hours end", quiet_changed, 62)
        lines.addLayout(row("From, to", begin, end))
        lines.addWidget(quiet_note)
        has_quiet = bool(settings.get("quietFrom") or settings.get("quietTo"))

        def switch_quiet(on):
            if not on or not has_quiet:
                begin.setText("22:00" if on else "")
                end.setText("07:00" if on else "")
            times_of_quiet.setVisible(on)
        quiet_switch = Switch("", "Quiet hours", switch_quiet)
        by_itself.row("Quiet hours", quiet_switch)
        by_itself.column.addWidget(times_of_quiet)
        quiet_changed()
        times_of_quiet.setVisible(has_quiet)
        quiet_switch.setChecked(has_quiet)
        has_quiet = False  # from now on, switching it on begins with the usual times
        stop = Card()
        stop.row("Stop everything", text("Ctrl+Alt+Esc"))
        stop.note(f"Works in every app. It ends what {settings.name()} is doing, also in the background, and says no to anything that waits for your OK." if app.stop_key.is_on else
                  "Another app uses these keys. “Stop everything”, by voice or in the menu by the clock, still works.")
        from microphonecard import MicrophoneCard  # they need this module
        from reachcard import ReachCard
        return self._page(wake, MicrophoneCard(app), quiet, by_itself, ReachCard(app), talk, stop)

    def _level_changed(self):
        self.brief_row.setVisible(moments.level() != "off")
        self.routine_row.setVisible(moments.level() == "more")
        rest = "t most one thing in half an hour, and never aloud in a call, in quiet hours, in silent mode, in a private session or while the screen is locked."
        self.level_note.setText({"off": f"By itself, {settings.name()} only tells you about timers, reminders and schedules that you set.", "important": "A" + rest, "more": "Also suggestions. A" + rest}[moments.level()])

    def _phrase_changed(self):
        own, wakes = settings.get("silentPhrase"), settings.get("wakeWord")
        is_refused = bool(own) and not wakeword.is_good_phrase(own)
        phrase, called = own or "silent mode", f"{settings.name()[:18]}, " if wakes else ""
        self.phrase_note.setText(
            "This phrase is too short or means something else already, so “silent mode” is used. Try two words that are easy to say." if is_refused else
            f"“{called}{phrase}” shows answers as text instead of speaking them. “Turn off {phrase}” brings the voice back."
            + ("" if wakes else " Hold Ctrl to say it."))
        dress(self.phrase_note, f"font-size: 11px; color: {WARNING.name()};" if is_refused else SMALL)

    def _name_wake(self):
        self.wake_label.setText(f"Wake on “{settings.name()[:18]}”")
        self.short.setVisible(len(wakeword.words(settings.name())) < 3)
        self._phrase_changed()

    def _renamed(self):
        self._name_wake()
        self.app.window.rename()
        self.app.tray.setToolTip(settings.name())


# Conversation

class ConversationPanel(Glass):
    def __init__(self, app):
        super().__init__()
        self.app, self._said = app, []
        outer = column(self, 12, (16, 14, 12, 12))
        self.new = Button("Start a new conversation", lambda: (app.new_conversation(), self.saved.setChecked(False)), icon="pencil", look="plain", size=(28, 26))
        self.saved = Button("Saved conversations", icon="list", look="plain", size=(28, 26), checkable=True, color=lambda: accent() if self.saved.isChecked() else white(0.8))
        self.saved.toggled.connect(self._show_saved)
        self.title = heading("Conversation")
        outer.addLayout(row(self.title, self.saved, self.new))
        from helpcard import HelpCard  # it needs this module
        self.help = HelpCard(app)
        outer.addWidget(self.help)
        inside = QWidget()
        inside.setObjectName("clear")
        self.lines = column(inside, 14, (0, 4, 6, 8))
        self.lines.addStretch()
        self.hint = text("What we talk about shows up here.", "font-size: 12px; color: rgba(255,255,255,0.55);")
        outer.addWidget(self.hint)
        self.area = scrolling(inside)
        bar = self.area.verticalScrollBar()
        bar.rangeChanged.connect(lambda low, high: bar.setValue(high))  # stay with the newest message
        outer.addWidget(self.area, 1)
        self.talks = TalkList(app, lambda talk: (app.open_talk(talk), self.saved.setChecked(False)))
        self.talks.hide()
        outer.addWidget(self.talks, 1)
        app.state.changed.connect(self._refresh)
        self._refresh()

    def _show_saved(self, on):
        self.title.setText("Saved conversations" if on else "Conversation")
        self.area.setVisible(not on)
        self.talks.setVisible(on)
        self.help.is_covered = on
        self.help.setVisible(not on and bool(helping.is_checking or settings.get("tourOpen")))
        self.hint.setVisible(not on and not self._said)

    def _refresh(self):
        log = self.app.state.log
        if self._said == log and log and not self.app.state.goal:
            return
        if log and log[-1].from_user:
            self.saved.setChecked(False)
        if self._said != log[:len(self._said)] or not log:  # a new conversation
            empty(self.lines)
            self.lines.addStretch()
            self._said = []
        for entry in log[len(self._said):]:
            self.lines.addWidget(self._message(entry.from_user, entry.text))
        self._said = list(log)
        if (goal := self.app.state.goal) and goal in [entry.id for entry in log]:  # a bookmark. Its place is known once the lines are laid out
            self.app.state.goal, line = None, self.lines.itemAt([entry.id for entry in log].index(goal) + 1).widget()
            QTimer.singleShot(300, line, lambda: self.area.verticalScrollBar().setValue(max(0, line.y() - 40)))
        self.new.setEnabled(bool(log))
        self.hint.setVisible(not log and not self.saved.isChecked())

    def _message(self, from_user, words):
        bubble = Words(words if from_user else re.sub(r"\*\*|`", "", words))
        bubble.setAccessibleName(f"{'You' if from_user else settings.name()}: {words}")
        if not from_user:
            return bubble
        # As wide as its words, up to the width of the panel.
        dress(bubble, "font-size: 13px;")
        bubble.ensurePolished()
        widest = max(bubble.fontMetrics().horizontalAdvance(line) for line in words.split("\n")) + 4
        bubble.setFixedWidth(min(176, widest))
        said, holder = QFrame(), QWidget()
        said.setObjectName("said")
        holder.setSizePolicy(QSizePolicy.Policy.Preferred, QSizePolicy.Policy.Maximum)
        inside, line = QHBoxLayout(said), QHBoxLayout(holder)
        inside.setContentsMargins(12, 8, 12, 8)
        inside.addWidget(bubble)
        line.setContentsMargins(30, 0, 0, 0)
        line.addStretch()
        line.addWidget(said)
        return holder


# The middle

class OrbArea(QWidget):
    """The orb as large as fits, with the words under it."""
    def __init__(self, app, press):
        super().__init__()
        self.app = app
        self.orb = Orb(app.state, press, always_shown=True)
        self.caption = Caption(app.state, backed=False)
        self.welcome = text("", "font-size: 25px; font-weight: 300; color: rgba(255,255,255,0.9);")
        self.hint = text("", "font-size: 12.5px; color: rgba(255,255,255,0.6);")
        for part in (self.orb, self.caption, self.welcome, self.hint):
            part.setParent(self)
        self.setProperty("dark", True)
        for part in (self.welcome, self.hint):
            part.setProperty("dark", True)
            dress(part, part.property("written"))
            part.setAlignment(Qt.AlignmentFlag.AlignCenter)
        QTimer(self, interval=30000, timeout=self.greet).start()
        app.state.changed.connect(self.greet)
        self.greet()

    def greet(self):
        hour, user, state = time.localtime().tm_hour, settings.get("userName"), self.app.state
        part = "Good morning" if 5 <= hour < 12 else "Good afternoon" if 12 <= hour < 18 else "Good evening"
        words = f"{part}, {user}" if user else part
        self.welcome.setText(self.welcome.fontMetrics().elidedText(words, Qt.TextElideMode.ElideRight, self.width() - 20))
        self.hint.setText(f"Say “{settings.name()}”, hold Ctrl, or type below" if settings.get("wakeWord") else "Hold Ctrl, click the orb, or type below")
        is_busy = state.phase != "idle" or bool(state.caption)
        self.caption.setVisible(is_busy)
        self.welcome.setVisible(not is_busy)
        self.hint.setVisible(not is_busy)

    def paintEvent(self, event):
        style.draw_stage(painter_for(self), QRectF(self.rect()).adjusted(0, 0, 0, -10))

    def resizeEvent(self, event):
        w, h = self.width(), self.height()
        side = max(120, min(w, h - 120, 460))
        top = (h - side - 120) // 2
        self.orb.setGeometry((w - side) // 2, top, side, side)
        under = top + side - 14
        self.caption.setGeometry(max(0, (w - 460) // 2), under, min(w, 460), 134)
        self.welcome.setGeometry(0, under + 8, w, 36)
        self.hint.setGeometry(0, under + 46, w, 20)
        self.greet()


class InputBar(Glass):
    def __init__(self, app, press):
        super().__init__(23, 1.1)
        self.app, self._press = app, press
        self.setFixedHeight(46)
        self.setMaximumWidth(540)
        self.deep = Button("Deep dive", None, "Deep dive", "sparkle", size=(102, 30), checkable=True,
                           hint="Your next request gets deeper work. Slower, and uses much more of your plan. Or just say “deep dive” in a request.")
        self.deep.clicked.connect(lambda on: setattr(app.state, "deep_next", on))
        self.ask = QLineEdit()
        self.ask.setObjectName("ask")
        self.ask.setPlaceholderText("Ask me anything")
        self.ask.setAccessibleName("Ask me anything")
        self.ask.returnPressed.connect(self._send)
        self.ask.textChanged.connect(self.refresh)
        self.ask.installEventFilter(self)
        self.act = Button("Talk", self._act, icon="mic", look="solid", size=(32, 32))
        line = QHBoxLayout(self)
        line.setContentsMargins(7, 7, 7, 7)
        line.setSpacing(8)
        for part in (self.deep, self.ask, self.act):
            line.addWidget(part)
        app.state.changed.connect(self.refresh)
        self.refresh()

    def eventFilter(self, box, event):
        if event.type() in (QEvent.Type.FocusIn, QEvent.Type.FocusOut):
            self.strength = 1.7 if event.type() == QEvent.Type.FocusIn else 1.1
            self.update()
        return False

    def refresh(self):
        self.deep.setChecked(self.app.state.deep_next)
        kind = "Send" if self.ask.text().strip() else "Stop" if self.app.state.phase != "idle" else "Talk"
        if self.act.accessibleName() != kind:
            self.act.change(icon={"Send": "up", "Stop": "stop", "Talk": "mic"}[kind], label=kind,
                            color=(lambda: white(1)) if kind == "Stop" else accent)

    def _act(self):
        self._send() if self.ask.text().strip() else self._press()

    def _send(self):
        words = self.ask.text().strip()
        if words and self.app.typed(words):
            self.ask.clear()


class Stage(QWidget):
    def __init__(self, app):
        super().__init__()
        self.app, self._shown_tasks = app, None
        press = lambda: app.stop() if app.state.phase != "idle" else app.listen(hands_free=True)
        self.orb, self.memory, self.activity, self.bar = OrbArea(app, press), MemoryView(app), ActivityView(app), InputBar(app, press)
        self.skills = SkillsView(app)
        self.skills.hide()
        self.memory.hide()
        self.activity.hide()
        self.consent = QWidget()
        question = column(self.consent, 9, (0, 0, 0, 14))
        self.whole = Glass(14)  # a note too long for the pop-up
        self.whole_text = Words(tallest=130)
        column(self.whole, 0, (12, 12, 12, 12)).addWidget(self.whole_text)
        question.addWidget(self.whole)
        answers = QHBoxLayout()
        answers.setSpacing(8)
        allow = Button("Allow", app.allow, "Allow", color=lambda: WARNING)
        allow.setFocusPolicy(Qt.FocusPolicy.NoFocus)  # by keyboard it takes holding Ctrl, so that no stray or made-up key press counts
        answers.addStretch()
        answers.addWidget(Button("Don't allow", lambda: app.answer(False), "Don't allow", color=lambda: white(0.85)))
        answers.addWidget(allow)
        answers.addStretch()
        question.addLayout(answers)
        self.longer = QWidget()
        spans = QHBoxLayout(self.longer)
        spans.setContentsMargins(0, 0, 0, 0)
        spans.setSpacing(8)
        spans.addStretch()
        self.lasting = []  # not in a private session, because they are written down
        for span, words in permissions.SPANS.items():
            button = Button(f"Allow: {words}", lambda span=span: app.allow(span), words, color=lambda: white(0.7))
            button.setFocusPolicy(Qt.FocusPolicy.NoFocus)
            spans.addWidget(button)
            if span != "conversation":
                self.lasting.append(button)
        spans.addStretch()
        question.addWidget(self.longer)
        self.level = text("", SMALL, wrap=True)
        self.level.setAlignment(Qt.AlignmentFlag.AlignCenter)
        question.addWidget(self.level)
        self.tasks, self.hits, self._shown_hits = column(spacing=6), column(spacing=6), ()
        lines = column(self, 0, (22, 0, 22, 0))
        lines.addWidget(self.orb, 1)
        lines.addWidget(self.memory, 1)
        lines.addWidget(self.activity, 1)
        lines.addWidget(self.skills, 1)
        lines.addWidget(self.consent)
        lines.addLayout(self._centred(self.hits))
        lines.addLayout(self._centred(self.tasks))
        middle = QHBoxLayout()
        middle.addWidget(self.bar)
        lines.addLayout(middle)
        app.state.changed.connect(self._refresh)
        self._refresh()

    def _centred(self, layout):
        line = QHBoxLayout()
        line.addStretch(1)
        line.addLayout(layout, 6)
        line.addStretch(1)
        return line

    def show_instead(self, memory, activity, skills):
        self.orb.setVisible(not (memory or activity or skills))
        self.skills.setVisible(skills)
        self.memory.setVisible(memory)
        self.activity.setVisible(activity)
        self._refresh()

    def _refresh(self):
        """Background work stays in view whichever panels are open."""
        self.consent.setVisible(self.app.state.phase == "asking")
        if asked := self.app.asked:
            level = f"Level {asked.level}, {permissions.LEVELS[asked.level]}."
            self.longer.setVisible(bool(asked.grant))
            self.whole.setVisible(asked.is_long)
            if self.whole_text.toPlainText() != asked.detail:
                self.whole_text.setPlainText(asked.detail)
            for button in self.lasting:
                button.setVisible(not privacy.is_on)
            self.level.setText(f"{level} For longer: {asked.grant.title[0].lower()}{asked.grant.title[1:]}." if asked.grant else f"{level} Asked every time.")
        if self._shown_hits != self.app.state.hits:
            self._shown_hits = self.app.state.hits
            empty(self.hits)
            for hit in self._shown_hits:
                self.hits.addWidget(self._hit(hit))
            self.hits.setContentsMargins(0, 0, 0, 10 if self._shown_hits else 0)
        tasks = [] if not self.activity.isHidden() else self.app.state.tasks  # there they have more room
        if self._shown_tasks == tasks:
            return
        self._shown_tasks = list(tasks)
        empty(self.tasks)
        for job in self._shown_tasks:
            self.tasks.addWidget(self._task(job))
        self.tasks.setContentsMargins(0, 0, 0, 10 if self._shown_tasks else 0)

    def _hit(self, hit):
        """A file that was found."""
        pill = Glass(17)
        pill.setFixedHeight(34)
        pill.setToolTip(hit.path)
        line = QHBoxLayout(pill)
        line.setContentsMargins(13, 0, 7, 0)
        words = Elided(f"{hit.name}  ·  {hit.place}", "font-size: 12px;")
        words.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Preferred)
        line.addWidget(words, 1)
        line.addWidget(Button(f"Open {hit.name}", lambda: self.app.open_file(hit), "Open"))
        line.addWidget(Button(f"Show {hit.name} in its folder", lambda: self.app.open_file(hit, in_folder=True), "Show in folder"))
        return pill

    def _task(self, job):
        pill = Glass(17)
        pill.setFixedHeight(34)
        line = QHBoxLayout(pill)
        line.setContentsMargins(13, 0, 7, 0)
        line.setSpacing(9)
        line.addWidget(Spinner())
        words = Elided(("Deep dive: " if job.is_deep else "") + job.prompt.replace("\n", " "), "font-size: 12px;")
        words.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Preferred)
        line.addWidget(words, 1)
        line.addWidget(Button("Cancel this task", lambda: self.app.brain.cancel(job), icon="cross", look="plain", size=(22, 22), color=lambda: white(0.8)))
        return pill


class Onboarding(QWidget):
    """The first launch: a name, an AI, and whether to listen for the name."""
    class Choice(QAbstractButton):
        def __init__(self, title, detail):
            super().__init__()
            self.setCheckable(True)
            self.setAutoExclusive(True)
            self.setText(title)
            self.setAccessibleName(title)
            self.setAccessibleDescription(detail)
            self.setFixedHeight(50)
            self.setCursor(Qt.CursorShape.PointingHandCursor)
            self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
            self.detail = detail

        def paintEvent(self, event):
            p, on = painter_for(self), self.isChecked()
            p.setPen(QPen(white(0.6), 1) if self.hasFocus() else Qt.PenStyle.NoPen)
            p.setBrush(white(0.09 if on else 0.05 if self.underMouse() else 0.03))
            p.drawRoundedRect(QRectF(self.rect()).adjusted(0.5, 0.5, -0.5, -0.5), 12, 12)
            p.setBrush(Qt.BrushStyle.NoBrush)
            p.setPen(QPen(accent(), 1.4))
            p.drawEllipse(QPointF(20, 25), 6.5, 6.5)
            if on:
                p.setBrush(accent())
                p.drawEllipse(QPointF(20, 25), 3, 3)
            font = self.font()
            font.setWeight(font.Weight.DemiBold)
            p.setFont(font)
            p.setPen(white(0.92))
            p.drawText(QRectF(38, 7, self.width() - 44, 18), Qt.AlignmentFlag.AlignVCenter, self.text())
            font.setWeight(font.Weight.Normal)
            font.setPixelSize(11)
            p.setFont(font)
            p.setPen(white(0.65))
            p.drawText(QRectF(38, 25, self.width() - 44, 16), Qt.AlignmentFlag.AlignVCenter, self.detail)

    def __init__(self, app):
        super().__init__()
        orb = Orb(app.state, lambda: None, always_shown=True)
        orb.setFixedSize(380, 380)
        big = text(settings.name(), "font-size: 34px; font-weight: 600;")
        left = column(spacing=0)
        left.addStretch()
        left.addWidget(orb, 0, Qt.AlignmentFlag.AlignHCenter)
        left.addWidget(big, 0, Qt.AlignmentFlag.AlignHCenter)
        left.addSpacing(14)
        choices = {}
        from suitedcard import SuitedCard  # it needs this module
        suited = SuitedCard(app, lambda: settings.get("provider") in choices and choices[settings.get("provider")].setChecked(True), is_first=True)
        suited.setFixedWidth(380)
        left.addWidget(suited, 0, Qt.AlignmentFlag.AlignHCenter)
        left.addStretch()

        panel = Glass()
        panel.setFixedWidth(420)
        lines = column(panel, 8, (22, 18, 22, 22))
        question = lambda words: lines.addWidget(text(words, "font-size: 15px; font-weight: 600; padding-top: 8px;"))
        wake_label = text("", "font-weight: 600;")
        def renamed():
            big.setText(settings.name()[:16])
            wake_label.setText(f"Wake up when I say “{settings.name()[:16]}”")
        renamed()
        question("What should I be called?")
        name = field("assistantName", "Eris", "What should I be called?", renamed)
        lines.addWidget(name)
        question("What should I call you?")
        lines.addWidget(field("userName", "Optional", "What should I call you?"))
        question("Which AI should I use?")
        status = Status(app.post)
        for provider, (title, detail) in ai.PROVIDERS.items():
            if provider == "custom":
                continue  # it needs an address, which has its place in the settings
            choice = self.Choice(title, detail)
            choice.setChecked(settings.get("provider") == provider)
            choice.toggled.connect(lambda on, p=provider: on and (settings.put("provider", p), status.check(), suited.show_advice()))
            choices[provider] = choice
            lines.addWidget(choice)
        lines.addLayout(row("Status", status))
        lines.addSpacing(8)
        lines.addLayout(row(wake_label, Switch("wakeWord", "Wake word")))
        lines.addWidget(text("Keeps the microphone on. Listening for the name happens only on this PC.", SMALL, wrap=True))
        lines.addSpacing(8)
        begin = Button("Wake up", app.begin, "Wake up", look="solid", size=(376, 42))
        lines.addWidget(begin)
        name.returnPressed.connect(app.begin)

        line = QHBoxLayout(self)
        line.addLayout(left, 1)
        line.addWidget(panel, 0, Qt.AlignmentFlag.AlignVCenter)


class MainWindow(QMainWindow):
    def __init__(self, app):
        super().__init__()
        self.app, self.page, self.stage, self.title, self.palette_view = app, 0, None, None, None
        self.setMinimumSize(960, 660)
        self.resize(1120, 740)
        QShortcut(QKeySequence(Qt.Key.Key_Escape), self, lambda: app.state.phase != "idle" and app.stop())
        QShortcut(QKeySequence("Ctrl+K"), self, self.find)
        app.state.changed.connect(self._back_to_orb)
        style.look_up()
        QGuiApplication.styleHints().colorSchemeChanged.connect(self._follow)
        self.setStyleSheet(sheet())
        self.rebuild()

    def _follow(self):
        if settings.get("appearance") == "system":
            self.restyle()

    def restyle(self):
        """The interface follows the orb's colour and the theme. Nothing is built anew, so nothing being written is lost."""
        style.look_up()
        self.setStyleSheet(sheet())
        self.app.state.changed.emit()
        for part in self.findChildren(QWidget):
            if written := part.property("written"):
                dress(part, written)
            part.update()
        self._color_title()

    def find(self, show=False):
        """Opens the palette, or closes it. show: only opens it."""
        if self.palette_view and self.palette_view.isVisible():
            return show or self.palette_view.close_it()
        if self.stage and self.app.state.phase != "asking":  # nothing may lie over a question
            state = self.app.state
            self.palette_view = PaletteView(self, palette.items(state.skills, [one.name for one in workspaces.everything()], state.talks, privacy.is_on, settings.get("silentMode"),
                                                                bool(state.log) and not privacy.keeps_talks()), self._go)

    def end_find(self):
        if self.palette_view and self.palette_view.isVisible():
            self.palette_view.close_it(is_done=False)

    def _go(self, item):
        """The same ways as the buttons and the text box."""
        what, *more = item.go
        app = self.app
        if what == "page" and more[0] in ("Conversation", "Settings"):
            (self.chat_button if more[0] == "Conversation" else self.settings_button).setChecked(True)
        elif what == "page":
            for button in self.views:
                button.setChecked(button.accessibleName() == more[0])
        elif what == "setting":
            self.settings_button.setChecked(True)
            self.settings_panel.reveal(*more)
        elif what == "say":
            app.typed(more[0])
        elif what == "skill":
            if kept := next((one for one in app.state.skills if one.id == more[0]), None):
                app.run_skill(kept, {}, f"Run {kept.skill.name}", True)
        elif what == "talk":
            if talk := next((one for one in app.state.talks if one.id == more[0]), None):
                self.chat_button.setChecked(True)
                app.open_talk(talk)
        elif what == "new":
            app.new_conversation()
        elif what == "private":
            app.set_private(True)
        elif what == "silent":
            app.set_silent(more[0])

    def resizeEvent(self, event):
        super().resizeEvent(event)
        if self.palette_view and self.palette_view.isVisible():
            self.palette_view.resizeEvent(event)

    def rebuild(self):
        page, app = Backdrop(self.app.state), self.app
        lines = column(page, 10, (14, 10, 14, 14))
        self.stage = self.title = None
        if settings.get("onboarded"):
            self.title = text("", "font-weight: 500; color: rgba(255,255,255,0.8);")
            self.title.setAlignment(Qt.AlignmentFlag.AlignCenter)
            chat, setup = settings.get("showChat"), settings.get("showSettings")
            self.stage = Stage(app)
            self.stage.setMinimumWidth(340)
            self.settings_panel = SettingsPanel(app, self)
            left, right = Drawer(ConversationPanel(app), 272, True, chat), Drawer(self.settings_panel, 316, False, setup)
            toggle = lambda name, icon, hint="": Button(name, None, icon=icon, look="glass", size=(36, 30), hint=hint, checkable=True)
            self.silent_button = toggle("Silent mode", "pane", "Silent mode: answers as text at the top of the screen, and a button that is always there")
            self.silent_button.setChecked(settings.get("silentMode"))
            self.silent_button.clicked.connect(app.set_silent)
            self.private_button = toggle("Private session", "eye", "Private session: a new conversation that leaves nothing on this PC")
            self.private_button.setChecked(privacy.is_on)
            self.private_button.clicked.connect(app.set_private)
            self.activity_button, self.memory_button = toggle("Activity", "clock"), toggle("Memory", "graph")
            self.skills_button = toggle("Skills", "wand")
            self.views = self.skills_button, self.activity_button, self.memory_button  # one at a time, in place of the orb

            def show(on, chosen):
                for other in self.views if on else ():
                    if other is not chosen:
                        other.setChecked(False)
                app.state.shows_skills = self.skills_button.isChecked()
                if not self.memory_button.isChecked():
                    app.state.timeline = None
                self.stage.show_instead(self.memory_button.isChecked(), self.activity_button.isChecked(), app.state.shows_skills)
            for button in self.views:
                button.toggled.connect(lambda on, button=button: show(on, button))
            self.held_button = Button("Things that wait", self._show_held, "1 thing waits", hint="What I wanted to tell you, but not aloud now")
            self.update_button = Button("Update Eris", self._update, "Update…", hint="Opens PowerShell and installs it. Eris restarts.")
            self.problem_button = Button("Problem with the AI", self._solve, "Problem…", color=lambda: WARNING)
            header = QHBoxLayout()
            header.setSpacing(8)
            left_side = QWidget()
            left_side.setFixedWidth(8 * 36 + 7 * 8)  # as wide as the buttons, so that the name sits in the middle
            QHBoxLayout(left_side).setContentsMargins(0, 0, 0, 0)
            left_side.layout().addWidget(self.problem_button, 0, Qt.AlignmentFlag.AlignLeft)
            left_side.layout().addWidget(self.update_button, 0, Qt.AlignmentFlag.AlignLeft)
            left_side.layout().addWidget(self.held_button, 0, Qt.AlignmentFlag.AlignLeft)
            header.addWidget(left_side)
            header.addWidget(self.title, 1)
            header.addWidget(Button("Find", self.find, icon="search", look="glass", size=(36, 30), hint="Find anything: Ctrl+K", color=lambda: white(0.8)))
            header.addWidget(self.private_button)
            header.addWidget(self.silent_button)
            header.addWidget(self.skills_button)
            header.addWidget(self.activity_button)
            header.addWidget(self.memory_button)
            for name, icon, drawer, key in [("Conversation", "chat", left, "showChat"), ("Settings", "sliders", right, "showSettings")]:
                button = toggle(name, icon)
                button.setChecked(settings.get(key))
                self.settings_button = button  # the last one
                self.chat_button = self.chat_button if drawer is right else button
                button.toggled.connect(lambda on, d=drawer, k=key: (settings.put(k, on), d.slide(on)))
                header.addWidget(button)
            lines.addLayout(header)
            body = QHBoxLayout()
            body.setSpacing(0)
            body.addWidget(left)
            body.addWidget(self.stage, 1)
            body.addWidget(right)
            lines.addLayout(body, 1)
        else:
            lines.addWidget(Onboarding(app))
        if self.palette_view and self.palette_view.isVisible():
            self.palette_view.close_it()
        self.setCentralWidget(page)
        self._back_to_orb()
        if self.stage:
            self.stage.bar.ask.setFocus()
        self.rename()

    def _update(self):
        if confirmed(self, "Update now?", f"This opens PowerShell and restarts {settings.name()}. Work in the background ends; skills go on afterwards.", "Update"):
            updates.install()

    def _show_held(self, beside=None):
        beside = beside or self.held_button
        menu = QMenu(beside)
        dress(menu, MENU)
        for one in self.app.state.held:
            part = menu.addMenu(" ".join(one.text.split()).replace("&", "&&")[:120])
            dress(part, MENU)
            part.addAction(moments.why(one.kind).split(" Say “")[0]).setEnabled(False)
            for choice, words in [("seen", "Seen"), ("not now", "Not today"), ("stop", "Switch this off")][:3 if moments.can_stop(one.kind) else 1]:
                part.addAction(words, lambda choice=choice, one=one: self.app.chose(choice, one))
        menu.exec(beside.mapToGlobal(beside.rect().bottomLeft()))

    def _solve(self):
        problem = self.app.state.problem
        if problem and problem[1]:
            run_in_powershell(problem[1])
        elif problem:
            self.settings_button.setChecked(True)

    def silent_changed(self):
        if self.stage:
            for control in (self.silent_button, self.settings_panel.silent):
                control.setChecked(settings.get("silentMode"))

    def private_changed(self):
        if self.stage:
            self.private_button.setChecked(privacy.is_on)
            self.end_find()  # it may still list conversations
            self.settings_panel.show_private()
            helping.on_change()  # the tour ticks nothing off then
            self.rename()

    def _back_to_orb(self):
        if not self.stage:
            return
        version, problem = self.app.state.update, self.app.state.problem
        self.problem_button.setVisible(bool(problem))
        if problem and self.problem_button.words != problem[0]:
            self.problem_button.change(words=problem[0])
            self.problem_button.setToolTip(f"Opens PowerShell and runs: {problem[1]}" if problem[1] else "Open the settings")
        held = len(self.app.state.held)
        self.held_button.setVisible(bool(held))
        if held and self.held_button.words != (words := "1 thing waits" if held == 1 else f"{held} things wait"):
            self.held_button.change(words=words)
        self.update_button.setVisible(bool(version) and not problem and not held)  # there is room for one
        if version and self.update_button.words != f"Update to {version}…":
            self.update_button.change(words=f"Update to {version}…")
        if self.app.state.phase != "idle" and not self.stage.memory.editor.isVisible() and not (self.app.state.phase == "speaking" and self.app.state.timeline):  # what is being written would be out of sight
            for button in self.views:
                button.setChecked(False)
        elif self.app.state.shows_skills:
            self.skills_button.setChecked(True)
        elif self.app.state.timeline:
            self.memory_button.setChecked(True)

    def rename(self):
        self.setWindowTitle(settings.name())
        if self.title:
            self.title.setText(settings.name()[:40] + (" · Private session" if privacy.is_on else ""))
            self.stage.orb.greet()

    def showEvent(self, event):
        super().showEvent(event)
        if (wanted := style.asks_contrast()) != style.contrast:
            style.contrast = wanted
            self.setStyleSheet(sheet())
            self.rebuild()
        self._color_title()

    def _color_title(self):
        if sys.platform == "win32":  # Windows 11: the title bar takes the window's colour. Older versions ignore this.
            import ctypes
            for what, value in [(35, 0xF9F6F4 if style.light else 0x070504)] + [(36, 0x1C120D if style.light else 0xFFFFFFFF)]:  # DWMWA_CAPTION_COLOR, DWMWA_TEXT_COLOR: as Windows has it on dark
                color = ctypes.c_uint(value)
                ctypes.windll.dwmapi.DwmSetWindowAttribute(ctypes.c_void_p(int(self.winId())), what, ctypes.byref(color), 4)

    def closeEvent(self, event):
        event.ignore()  # she stays in the notification area
        self.hide()

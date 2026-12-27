"""The command centre: the orb, with the conversation and the settings sliding in from the sides."""
import os, re, subprocess, sys, threading, time
from PySide6.QtCore import QEvent, QPointF, QRectF, Qt, QTimer
from PySide6.QtGui import QColor, QKeySequence, QPen, QShortcut
from PySide6.QtWidgets import (QAbstractButton, QButtonGroup, QColorDialog, QFrame, QHBoxLayout, QLineEdit, QMainWindow,
                               QScrollArea, QSizePolicy, QWidget)
import memory, settings, wakeword
import provider as ai
from memorymap import MemoryView
from orb import PRESETS, Caption, Orb, phase_color, tint
from style import (WARNING, Backdrop, Button, Drawer, Elided, Glass, Segments, Slider, Spinner, Switch, Words, accent, column, empty, faded, field, heading,
                   painter_for, row, sheet, text, white)

SMALL = "font-size: 11px; color: rgba(255,255,255,0.6);"


def scrolling(widget):
    area = QScrollArea()
    area.setWidgetResizable(True)
    area.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
    area.setWidget(widget)
    area.viewport().setAutoFillBackground(False)
    return area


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
            step = ai.missing_step(provider)
            self._post(lambda: self._answer(asked, step))
        threading.Thread(target=work, daemon=True).start()

    def _answer(self, asked, step):
        try:
            if asked != self._asked:
                return
            if step:
                self._show(Button("Set up", lambda: self._run(step), "Set up…", color=lambda: WARNING, hint=step))
                self._timer.start()
            else:
                ready = text("✓ Ready")
                ready.setObjectName("ready")
                self._show(ready)
        except RuntimeError:
            pass  # the window changed meanwhile

    def _show(self, widget):
        empty(self._row)
        self._row.addWidget(widget)

    def _run(self, step):
        subprocess.Popen(["powershell", "-NoExit", "-ExecutionPolicy", "Bypass", "-Command", step],
                         creationflags=getattr(subprocess, "CREATE_NEW_CONSOLE", 0))


# Settings

class Card(QFrame):
    """A group of related settings."""
    def __init__(self):
        super().__init__()
        self.setObjectName("card")
        self.setStyleSheet("#card { background: rgba(255,255,255,0.04); border-radius: 16px; }")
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
        p.setBrush(QColor(0, 0, 0, 77))
        p.drawRoundedRect(QRectF(self.rect()).adjusted(0.5, 0.5, -0.5, -0.5), 12, 12)
        centre = QPointF(10 + settings.get("orbX") * (self.width() - 20), 10 + (1 - settings.get("orbY")) * (self.height() - 20))
        p.setPen(Qt.PenStyle.NoPen)
        for size, alpha in [(17, 0.12), (13.5, 0.22), (10, 1)]:
            p.setBrush(faded(color, alpha))
            p.drawEllipse(centre, size, size)


class SettingsPanel(Glass):
    PAGES = ["Voice", "Orb", "AI", "Listening"]

    def __init__(self, app, centre):
        super().__init__()
        self.app = app
        outer = column(self, 14, (16, 16, 16, 12))
        outer.addWidget(heading("Settings"))
        pages = [self._voice(), self._orb(), self._ai(), self._listening()]
        def show(index):
            centre.page = index
            for i, area in enumerate(pages):
                area.setVisible(i == index)
        outer.addWidget(Segments("Settings page", list(enumerate(self.PAGES)), centre.page, show))
        for area in pages:
            outer.addWidget(area, 1)
        show(centre.page)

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
        names, voice, app = Card(), Card(), self.app
        names.row("Name", field("assistantName", "Eris", "Name", self._renamed, 140))
        names.row("Calls you", field("userName", "Nothing", "Calls you", width=140))
        voice.stack("Voice", self._choice("Voice", "voice", [(v, v.capitalize()) for v in ("lily", "emma", "alice", "isabella")], app.preview_voice))
        voice.slider("Pace", "pace", 0.8, 1.3, 0.05, "{:.2f}×".format, app.preview_voice)
        return self._page(names, voice)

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
        brain, deep, notes, app = Card(), Card(), Card(), self.app
        status = Status(app.post)
        models = {
            "claude": self._choice("Model", "claudeModel", [("haiku", "Haiku"), ("sonnet", "Sonnet"), ("opus", "Opus")]),
            "chatgpt": field("chatgptModel", "Automatic", "Model"),
            "local": field("localModel", "gpt-oss:20b", "Model", lambda: recheck.start()),
        }
        recheck = QTimer(self, singleShot=True, interval=800, timeout=status.check)  # once the user has finished typing
        def show():
            for provider, control in models.items():
                control.setVisible(provider == settings.get("provider"))
            detail.setText(("The strongest model, more thinking and helpers working side by side. Slow, and uses much more of your plan."
                            if settings.get("provider") == "claude" else
                            "The most thinking this model can do. The strongest model and helpers need Claude.")
                           + " When this is off, say “deep dive” in a request to get it once.")
        brain.column.addWidget(self._choice("AI", "provider", [(p, ai.title(p)) for p in ai.PROVIDERS], lambda: (show(), status.check())))
        brain.row("Status", status)
        brain.column.addWidget(text("Model"))
        for control in models.values():
            brain.column.addWidget(control)
        brain.stack("Thinking", self._choice("Thinking", "effort", [("low", "Quick"), ("medium", "Medium"), ("high", "Deep")]))
        brain.note("Bigger models and deeper thinking are slower and use more of your plan.")
        self.deep = Switch("deepDive", "Deep dive every time", lambda on: app.window.deep_changed())
        deep.row("Deep dive every time", self.deep)
        detail = deep.note("")
        notes.row("Remember things", Switch("remember", "Remember things"))
        notes.note("Keeps short notes on this PC about you, your projects and where things are. Only the ones that fit a request are sent to your AI.")
        notes.row("Notes", Button("Show the note files", self._show_files, "Show files"))
        show()
        return self._page(brain, deep, notes)

    def _show_files(self):
        memory.folder().mkdir(parents=True, exist_ok=True)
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
        lines.addLayout(row("Not hearing it?", forget, teach))
        extra.setVisible(settings.get("wakeWord"))
        wake.row(self.wake_label, Switch("wakeWord", "Wake word", lambda on: (extra.setVisible(on), app.update_standby(), self._phrase_changed())))
        wake.column.addWidget(extra)
        silence = []
        talk.row("Keep talking", Switch("keepListening", "Keep the conversation going", lambda on: silence[0].setEnabled(on)))
        silence.append(talk.slider("End after silence", "endSilence", 3, 15, 1, "{:.0f} s".format))
        silence[0].setEnabled(settings.get("keepListening"))
        talk.slider("Answer after a pause of", "pause", 0.8, 3, 0.1, "{:.1f} s".format)
        talk.slider("Hold Ctrl for", "hold", 0.6, 3, 0.2, "{:.1f} s".format)
        quiet = Card()
        self.silent = Switch("silentMode", "Silent mode", lambda on: app.apply_silent())
        quiet.row("Silent mode", self.silent)
        quiet.row("Say", field("silentPhrase", "silent mode", "Phrase for silent mode", self._phrase_changed, 180))
        self.phrase_note = quiet.note("")
        self._name_wake()
        return self._page(wake, quiet, talk)

    def _phrase_changed(self):
        own, wakes = settings.get("silentPhrase"), settings.get("wakeWord")
        is_refused = bool(own) and not wakeword.is_good_phrase(own)
        phrase, called = own or "silent mode", f"{settings.name()[:18]}, " if wakes else ""
        self.phrase_note.setText(
            "This phrase is too short or means something else already, so “silent mode” is used. Try two words that are easy to say." if is_refused else
            f"“{called}{phrase}” shows answers as text instead of speaking them. “Turn off {phrase}” brings the voice back."
            + ("" if wakes else " Hold Ctrl to say it."))
        self.phrase_note.setStyleSheet(f"font-size: 11px; color: {WARNING.name()};" if is_refused else SMALL)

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
        self.new = Button("Start a new conversation", app.new_conversation, icon="pencil", look="plain", size=(28, 26))
        outer.addLayout(row(heading("Conversation"), self.new))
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
        app.state.changed.connect(self._refresh)
        self._refresh()

    def _refresh(self):
        log = self.app.state.log
        if self._said == log and log:
            return
        if self._said != log[:len(self._said)] or not log:  # a new conversation
            empty(self.lines)
            self.lines.addStretch()
            self._said = []
        for entry in log[len(self._said):]:
            self.lines.addWidget(self._message(*entry))
        self._said = list(log)
        self.new.setEnabled(bool(log))
        self.hint.setVisible(not log)

    def _message(self, from_user, words):
        bubble = Words(words if from_user else re.sub(r"\*\*|`", "", words))
        bubble.setAccessibleName(f"{'You' if from_user else settings.name()}: {words}")
        if not from_user:
            return bubble
        # As wide as its words, up to the width of the panel.
        bubble.setStyleSheet("font-size: 13px;")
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
        self.welcome = text("", "font-size: 25px; font-weight: 300;")
        self.hint = text("", "font-size: 12.5px; color: rgba(255,255,255,0.6);")
        for part in (self.orb, self.caption, self.welcome, self.hint):
            part.setParent(self)
        for part in (self.welcome, self.hint):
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
                           hint="Every request gets deeper work. Slower, and uses much more of your plan. Or just say “deep dive” in a request.")
        self.deep.setChecked(settings.get("deepDive"))
        self.deep.toggled.connect(lambda on: (settings.put("deepDive", on), app.window.deep_changed()))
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
        kind = "Send" if self.ask.text().strip() else "Stop" if self.app.state.phase != "idle" else "Talk"
        if self.act.accessibleName() != kind:
            self.act.change(icon={"Send": "up", "Stop": "stop", "Talk": "mic"}[kind], label=kind,
                            color=(lambda: QColor(255, 255, 255)) if kind == "Stop" else accent)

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
        self.orb, self.memory, self.bar = OrbArea(app, press), MemoryView(app), InputBar(app, press)
        self.memory.hide()
        self.tasks = column(spacing=6)
        lines = column(self, 0, (22, 0, 22, 0))
        lines.addWidget(self.orb, 1)
        lines.addWidget(self.memory, 1)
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

    def show_memory(self, on):
        self.orb.setVisible(not on)
        self.memory.setVisible(on)

    def _refresh(self):
        """Background work stays in view whichever panels are open."""
        if self._shown_tasks == self.app.state.tasks:
            return
        self._shown_tasks = list(self.app.state.tasks)
        empty(self.tasks)
        for job in self._shown_tasks:
            self.tasks.addWidget(self._task(job))
        self.tasks.setContentsMargins(0, 0, 0, 10 if self._shown_tasks else 0)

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
            choice = self.Choice(title, detail)
            choice.setChecked(settings.get("provider") == provider)
            choice.toggled.connect(lambda on, p=provider: on and (settings.put("provider", p), status.check()))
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
        self.app, self.page, self.stage, self.title = app, 0, None, None
        self.setMinimumSize(960, 660)
        self.resize(1120, 740)
        QShortcut(QKeySequence(Qt.Key.Key_Escape), self, lambda: app.state.phase != "idle" and app.stop())
        app.state.changed.connect(self._back_to_orb)
        self.setStyleSheet(sheet())
        self.rebuild()

    def restyle(self):
        """The interface follows the orb's colour."""
        self.setStyleSheet(sheet())
        self.app.state.changed.emit()
        for part in self.findChildren(QWidget):
            part.update()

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
            self.memory_button = toggle("Memory", "graph")
            self.memory_button.toggled.connect(self.stage.show_memory)
            header = QHBoxLayout()
            header.setSpacing(8)
            header.addSpacing(4 * 36 + 3 * 8)  # as wide as the buttons, so that the name sits in the middle
            header.addWidget(self.title, 1)
            header.addWidget(self.silent_button)
            header.addWidget(self.memory_button)
            for name, icon, drawer, key in [("Conversation", "chat", left, "showChat"), ("Settings", "sliders", right, "showSettings")]:
                button = toggle(name, icon)
                button.setChecked(settings.get(key))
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
        self.setCentralWidget(page)
        self.rename()

    def deep_changed(self):
        """The switch in the settings and the button by the text box are the same setting."""
        for control in (self.stage.bar.deep, self.settings_panel.deep):
            control.setChecked(settings.get("deepDive"))

    def silent_changed(self):
        if self.stage:
            for control in (self.silent_button, self.settings_panel.silent):
                control.setChecked(settings.get("silentMode"))

    def _back_to_orb(self):
        if self.stage and self.app.state.phase != "idle" and self.memory_button.isChecked():
            self.memory_button.setChecked(False)

    def rename(self):
        self.setWindowTitle(settings.name())
        if self.title:
            self.title.setText(settings.name()[:40])
            self.stage.orb.greet()

    def showEvent(self, event):
        super().showEvent(event)
        if sys.platform == "win32":  # Windows 11: the title bar takes the window's colour. Older versions ignore this.
            import ctypes
            color = ctypes.c_int(0x070504)
            ctypes.windll.dwmapi.DwmSetWindowAttribute(ctypes.c_void_p(int(self.winId())), 35, ctypes.byref(color), 4)  # DWMWA_CAPTION_COLOR

    def closeEvent(self, event):
        event.ignore()  # she stays in the notification area
        self.hide()

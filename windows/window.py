"""The main window: first-launch questions, then conversation, orb and settings side by side."""
import subprocess, threading
from PySide6.QtCore import QPointF, QRectF, Qt, QTimer
from PySide6.QtGui import QColor, QLinearGradient, QPainter, QPen, QPolygonF, QRadialGradient
from PySide6.QtWidgets import (QCheckBox, QComboBox, QFrame, QHBoxLayout, QLabel, QLineEdit, QMainWindow, QProgressBar,
                               QPushButton, QRadioButton, QScrollArea, QSizePolicy, QSlider, QVBoxLayout, QWidget)
import provider as ai
import settings
from orb import Caption, Orb, phase_color

CYAN, MAGENTA = QColor(82, 224, 255), QColor(255, 84, 173)
STYLE = f"""
* {{ font-family: 'Segoe UI Variable Text', 'Segoe UI'; font-size: 13px; color: rgba(255,255,255,0.9); }}
QLabel, QRadioButton, QScrollArea, #clear {{ background: transparent; border: none; }}
QLineEdit, QComboBox {{ background: rgba(255,255,255,0.07); border: 1px solid rgba(255,255,255,0.1); border-radius: 6px; padding: 5px 8px; }}
QLineEdit:focus, QComboBox:focus {{ border-color: {CYAN.name()}; }}
QComboBox::drop-down {{ border: none; width: 18px; }}
QComboBox QAbstractItemView {{ background: #0b1420; border: 1px solid #23465a; selection-background-color: #17485c; }}
QPushButton {{ background: rgba(255,255,255,0.09); border: 1px solid transparent; border-radius: 6px; padding: 5px 12px; }}
QPushButton:hover {{ background: rgba(255,255,255,0.16); }}
QPushButton:focus {{ border-color: {CYAN.name()}; }}
QPushButton:disabled {{ color: rgba(255,255,255,0.35); }}
QPushButton#main {{ background: {CYAN.name()}; color: black; font-weight: 600; padding: 10px; border-radius: 10px; }}
QPushButton#main:hover {{ background: #8cebff; }}
QPushButton#setup {{ color: {MAGENTA.name()}; }}
QLineEdit#ask {{ border-radius: 21px; padding: 0 18px; min-height: 40px; font-size: 14px; border-color: rgba(82,224,255,0.25); }}
QLineEdit#ask:focus {{ border-color: rgba(82,224,255,0.75); }}
QSlider::groove:horizontal {{ height: 4px; border-radius: 2px; background: rgba(255,255,255,0.13); }}
QSlider::sub-page:horizontal {{ background: rgba(82,224,255,0.55); border-radius: 2px; }}
QSlider::handle:horizontal {{ width: 16px; height: 16px; margin: -6px 0; border-radius: 8px; background: #e4e9ee; }}
QSlider::handle:horizontal:focus {{ background: {CYAN.name()}; }}
QProgressBar {{ background: rgba(255,255,255,0.1); border: none; border-radius: 1px; max-height: 3px; }}
QProgressBar::chunk {{ background: {CYAN.name()}; }}
QScrollBar:vertical {{ width: 6px; background: transparent; }}
QScrollBar::handle:vertical {{ background: rgba(255,255,255,0.18); border-radius: 3px; min-height: 30px; }}
QScrollBar::add-line, QScrollBar::sub-line, QScrollBar::add-page, QScrollBar::sub-page {{ background: none; height: 0; }}
"""


def text(words, style="", wrap=False):
    label = QLabel(words)
    label.setTextFormat(Qt.TextFormat.PlainText)
    label.setStyleSheet(style)
    label.setWordWrap(wrap)
    return label


def heading(words):
    return text(words.upper(), f"font: 700 11px 'Cascadia Mono', Consolas, monospace; letter-spacing: 3px; color: {CYAN.name()};")


def button(words, action, name="", label=""):
    b = QPushButton(words, clicked=lambda: action())
    b.setObjectName(name)
    b.setAccessibleName(label or words)
    b.setToolTip(label)
    b.setCursor(Qt.CursorShape.PointingHandCursor)
    return b


def empty(layout):
    while item := layout.takeAt(0):
        if item.widget():
            item.widget().deleteLater()


class Panel(QFrame):
    """A dark plate with two cut corners and a neon edge."""
    def __init__(self, width):
        super().__init__()
        self.setFixedWidth(width)
        self.column = QVBoxLayout(self)
        self.column.setContentsMargins(16, 20, 16, 18)
        self.column.setSpacing(11)

    def paintEvent(self, event):
        w, h, cut = self.width() - 1, self.height() - 1, 16
        shape = QPolygonF([QPointF(*p) for p in [(cut, 0), (w, 0), (w, h - cut), (w - cut, h), (0, h), (0, cut)]])
        edge = QLinearGradient(0, 0, w, h)
        for stop, color, alpha in [(0, CYAN, 0.6), (0.5, CYAN, 0.15), (1, MAGENTA, 0.45)]:
            color = QColor(color)
            color.setAlphaF(alpha)
            edge.setColorAt(stop, color)
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.setBrush(QColor(5, 10, 18, 215))
        painter.setPen(QPen(edge, 1))
        painter.drawPolygon(shape)


class Backdrop(QWidget):
    def __init__(self, state):
        super().__init__()
        self.state = state
        state.changed.connect(self.update)

    def paintEvent(self, event):
        painter = QPainter(self)
        painter.fillRect(self.rect(), QColor(2, 4, 8))
        glow = QRadialGradient(QPointF(self.rect().center()), max(self.width(), self.height()) * 0.55)
        color = phase_color(self.state.phase)
        color.setAlphaF(0.13)
        glow.setColorAt(0, color)
        glow.setColorAt(1, QColor(0, 0, 0, 0))
        painter.fillRect(self.rect(), glow)
        painter.setPen(QColor(82, 224, 255, 12))
        for x in range(0, self.width(), 32):
            painter.drawLine(x, 0, x, self.height())
        for y in range(0, self.height(), 32):
            painter.drawLine(0, y, self.width(), y)


class Switch(QCheckBox):
    def __init__(self, key, label):
        super().__init__()
        self.setAccessibleName(label)
        self.setFixedSize(38, 22)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setChecked(settings.get(key))
        self.toggled.connect(lambda on: settings.put(key, on))

    def hitButton(self, point):
        return self.rect().contains(point)

    def paintEvent(self, event):
        painter = QPainter(self)
        painter.setRenderHint(QPainter.RenderHint.Antialiasing)
        painter.setPen(QPen(CYAN) if self.hasFocus() else Qt.PenStyle.NoPen)
        painter.setBrush(QColor(46, 160, 190) if self.isChecked() else QColor(255, 255, 255, 40))
        painter.drawRoundedRect(QRectF(self.rect()).adjusted(1, 1, -1, -1), 10, 10)
        painter.setPen(Qt.PenStyle.NoPen)
        painter.setBrush(QColor(235, 240, 245))
        painter.drawEllipse(QRectF(19 if self.isChecked() else 3, 3, 16, 16))


class Choice(QComboBox):
    def __init__(self, key, options, label, then=lambda: None):
        super().__init__()
        self.setAccessibleName(label)
        for value, words in options:
            self.addItem(words, value)
        self.setCurrentIndex(max(0, self.findData(settings.get(key))))
        self.currentIndexChanged.connect(lambda: (settings.put(key, self.currentData()), then()))

    def wheelEvent(self, event):
        event.ignore()  # scrolling the panel must not change settings


class Slider(QSlider):
    def wheelEvent(self, event):
        event.ignore()


def field(key, placeholder, label, then=lambda: None):
    line = QLineEdit(settings.get(key))
    line.setPlaceholderText(placeholder)
    line.setAccessibleName(label)
    line.textChanged.connect(lambda words: (settings.put(key, words), then()))
    return line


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
                self._show(button("Set up…", lambda: self._run(step), "setup", step))
                self._timer.start()
            else:
                self._show(text("✓ Ready", f"color: {CYAN.name()};"))
        except RuntimeError:
            pass  # the window changed meanwhile

    def _show(self, widget):
        empty(self._row)
        self._row.addWidget(widget)

    def _run(self, step):
        subprocess.Popen(["powershell", "-NoExit", "-ExecutionPolicy", "Bypass", "-Command", step],
                         creationflags=getattr(subprocess, "CREATE_NEW_CONSOLE", 0))


def row(words, control):
    line = QHBoxLayout()
    label = words if isinstance(words, QLabel) else text(words)
    line.addWidget(label)
    line.addStretch()
    line.addWidget(control)
    return line


class SettingsPanel(Panel):
    def __init__(self, app):
        super().__init__(284)
        inside = QWidget()
        inside.setObjectName("clear")
        self.rows = QVBoxLayout(inside)
        self.rows.setContentsMargins(0, 0, 8, 0)
        self.rows.setSpacing(11)
        area = QScrollArea()
        area.setWidgetResizable(True)
        area.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        area.setWidget(inside)
        area.viewport().setAutoFillBackground(False)
        self.column.addWidget(area)
        add = self.rows.addLayout

        self.rows.addWidget(heading("Assistant"))
        wake_label = text("")
        def renamed():
            wake_label.setText(f"Wake on “{settings.name()}”")
            app.window.rename()
        name, user = field("assistantName", "Eris", "Name", renamed), field("userName", "Nothing", "Calls you")
        for line in (name, user):
            line.setFixedWidth(120)
        add(row("Name", name))
        add(row("Calls you", user))
        add(row("Voice", Choice("voice", [(v, v.capitalize()) for v in ("lily", "emma", "alice", "isabella")], "Voice", app.preview_voice)))
        self._slider("Pace", "pace", 0.8, 1.3, 0.05, "{:.2f}×", app.preview_voice)

        self.rows.addSpacing(10)
        self.rows.addWidget(heading("Intelligence"))
        status = Status(app.post)
        models = {
            "claude": Choice("claudeModel", [("haiku", "Haiku"), ("sonnet", "Sonnet"), ("opus", "Opus")], "Model"),
            "chatgpt": field("chatgptModel", "Automatic", "Model"),
            "local": field("localModel", "gpt-oss:20b", "Model"),
        }
        def show_model():
            for provider, control in models.items():
                control.setVisible(provider == settings.get("provider"))
        add(row("AI", Choice("provider", [(p, ai.title(p)) for p in ai.PROVIDERS], "AI", lambda: (show_model(), status.check()))))
        add(row("Status", status))
        line = QHBoxLayout()
        line.addWidget(text("Model"))
        line.addStretch()
        for control in models.values():
            control.setFixedWidth(120)
            line.addWidget(control)
        add(line)
        show_model()
        add(row("Thinking", Choice("effort", [("low", "Quick"), ("medium", "Medium"), ("high", "Deep")], "Thinking")))
        self.rows.addWidget(text("Bigger models and deeper thinking are slower and use more of your plan.",
                                 "font-size: 11px; color: rgba(255,255,255,0.6);", wrap=True))

        self.rows.addSpacing(10)
        self.rows.addWidget(heading("Listening"))
        teach = button("Teach…", app.teach_name, label="Learn how my name sounds")
        wake = Switch("wakeWord", "Wake word")
        wake.toggled.connect(lambda on: (teach.setEnabled(on), app.update_standby()))
        teach.setEnabled(settings.get("wakeWord"))
        add(row(wake_label, wake))
        add(row("Not hearing it?", teach))
        add(row("Keep the conversation going", Switch("keepListening", "Keep the conversation going")))
        self._slider("End after silence", "endSilence", 3, 15, 1, "{:.0f} s")
        self._slider("Answer after a pause of", "pause", 0.8, 3, 0.1, "{:.1f} s")
        self._slider("Hold Ctrl for", "hold", 0.6, 3, 0.2, "{:.1f} s")
        self.rows.addStretch()
        wake_label.setText(f"Wake on “{settings.name()}”")

    def _slider(self, words, key, low, high, step, form, then=lambda: None):
        value = text(form.format(settings.get(key)), f"color: {CYAN.name()};")
        slider = Slider(Qt.Orientation.Horizontal)
        slider.setAccessibleName(words)
        slider.setRange(0, round((high - low) / step))
        slider.setValue(round((settings.get(key) - low) / step))
        def moved(position):
            number = round(low + position * step, 2)
            value.setText(form.format(number))
            settings.put(key, float(number))
        slider.valueChanged.connect(moved)
        slider.sliderReleased.connect(then)
        self.rows.addLayout(row(words, value))
        self.rows.addWidget(slider)


class ConversationPanel(Panel):
    def __init__(self, app):
        super().__init__(264)
        self.app, self._logged = app, -1
        self.new = button("New", app.new_conversation, label="Start a new conversation")
        self.column.addLayout(row(heading("Conversation"), self.new))
        self.tasks = QVBoxLayout()
        self.column.addLayout(self.tasks)
        self.log = text("", "font-size: 13px;", wrap=True)
        self.log.setTextFormat(Qt.TextFormat.RichText)
        self.log.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        self.log.setAlignment(Qt.AlignmentFlag.AlignTop)
        self.area = QScrollArea()
        self.area.setWidgetResizable(True)
        self.area.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.area.setWidget(self.log)
        self.area.viewport().setAutoFillBackground(False)
        bar = self.area.verticalScrollBar()
        bar.rangeChanged.connect(lambda low, high: bar.setValue(high))  # stay with the newest message
        self.column.addWidget(self.area, 1)
        self._shown_tasks = None
        app.state.changed.connect(self._refresh)
        self._refresh()

    def _refresh(self):
        from html import escape
        state = self.app.state
        if self._shown_tasks != state.tasks:
            self._shown_tasks = list(state.tasks)
            empty(self.tasks)
            for job in state.tasks:
                self.tasks.addWidget(self._task(job))
        if self._logged == len(state.log):
            return
        self._logged = len(state.log)
        self.new.setEnabled(bool(state.log))
        said = "".join(
            f"<p style='margin: 0 0 14px 0'><span style='font-size: 11px; font-weight: 600; "
            f"color: {(MAGENTA if from_user else CYAN).name()}'>{'You' if from_user else escape(settings.name())}</span><br>"
            f"{escape(words).replace(chr(10), '<br>')}</p>" for from_user, words in state.log)
        self.log.setText(said or "<span style='color: #99a0a8'>Hold the Ctrl key, click the orb, or type below.</span>")

    def _task(self, job):
        box = QFrame()
        box.setStyleSheet("QFrame { background: rgba(82,224,255,0.09); border-radius: 7px; }")
        column = QVBoxLayout(box)
        column.setContentsMargins(9, 7, 7, 8)
        short = job.prompt if len(job.prompt) < 70 else job.prompt[:67] + "…"
        words = text(short, "font-size: 12px; background: transparent;", wrap=True)
        words.setSizePolicy(QSizePolicy.Policy.Expanding, QSizePolicy.Policy.Preferred)
        line = QHBoxLayout()
        line.addWidget(words, 1)
        line.addWidget(button("✕", lambda: self.app.brain.cancel(job), label="Cancel this task"))
        busy = QProgressBar()
        busy.setRange(0, 0)
        busy.setTextVisible(False)
        column.addLayout(line)
        column.addWidget(busy)
        return box


class Stage(QWidget):
    def __init__(self, app):
        super().__init__()
        self.app = app
        orb = Orb(app.state, self._press, always_shown=True)
        orb.setFixedSize(400, 400)
        caption = Caption(app.state, backed=False)
        caption.setFixedSize(430, 130)
        self.ask = QLineEdit()
        self.ask.setObjectName("ask")
        self.ask.setPlaceholderText("Ask me anything")
        self.ask.setAccessibleName("Ask me anything")
        self.ask.returnPressed.connect(self._send)
        self.ask.textChanged.connect(self._refresh)
        self.act = button("", self._act)
        self.act.setFixedSize(76, 42)
        line = QHBoxLayout()
        line.setSpacing(8)
        line.addWidget(self.ask)
        line.addWidget(self.act)
        column = QVBoxLayout(self)
        column.setContentsMargins(24, 0, 24, 0)
        column.addStretch()
        column.addWidget(orb, 0, Qt.AlignmentFlag.AlignHCenter)
        column.addWidget(caption, 0, Qt.AlignmentFlag.AlignHCenter)
        column.addStretch()
        column.addLayout(line)
        app.state.changed.connect(self._refresh)
        self._refresh()

    def _refresh(self):
        active = self.app.state.phase != "idle"
        words = "Send" if self.ask.text().strip() else "Stop" if active else "Talk"
        if self.act.text() != words:
            self.act.setText(words)
            self.act.setAccessibleName(words)
            color = MAGENTA if words == "Stop" else CYAN
            self.act.setStyleSheet(f"background: {color.name()}; color: black; font-weight: 600; border-radius: 21px;")

    def _press(self):
        self.app.stop() if self.app.state.phase != "idle" else self.app.listen(hands_free=True)

    def _act(self):
        self._send() if self.ask.text().strip() else self._press()

    def _send(self):
        if words := self.ask.text().strip():
            self.ask.clear()
            self.app.ask(words, typed=True)


class Onboarding(QWidget):
    """The first launch: a name, an AI, and whether to listen for the name."""
    def __init__(self, app):
        super().__init__()
        orb = Orb(app.state, lambda: None, always_shown=True)
        orb.setFixedSize(380, 380)
        big = text(settings.name(), "font-size: 34px; font-weight: 600;")
        left = QVBoxLayout()
        left.addStretch()
        left.addWidget(orb, 0, Qt.AlignmentFlag.AlignHCenter)
        left.addWidget(big, 0, Qt.AlignmentFlag.AlignHCenter)
        left.addStretch()

        panel = Panel(420)
        panel.setSizePolicy(QSizePolicy.Policy.Fixed, QSizePolicy.Policy.Maximum)
        add = panel.column.addWidget
        question = lambda words: add(text(words, "font-size: 15px; font-weight: 600; padding-top: 8px;"))
        wake_label = text("", "font-weight: 600;")
        def renamed():
            big.setText(settings.name())
            wake_label.setText(f"Wake up when I say “{settings.name()}”")
        renamed()
        question("What should I be called?")
        name = field("assistantName", "Eris", "What should I be called?", renamed)
        add(name)
        question("What should I call you?")
        add(field("userName", "Optional", "What should I call you?"))
        question("Which AI should I use?")
        status = Status(app.post)
        for provider, (title, detail) in ai.PROVIDERS.items():
            choice = QRadioButton(title)
            choice.setStyleSheet("font-weight: 600;")
            choice.setAccessibleDescription(detail)
            choice.setChecked(settings.get("provider") == provider)
            choice.toggled.connect(lambda on, p=provider: on and (settings.put("provider", p), status.check()))
            add(choice)
            add(text(detail, "font-size: 11px; color: rgba(255,255,255,0.65); padding-left: 22px;"))
        panel.column.addLayout(row("Status", status))
        panel.column.addSpacing(8)
        panel.column.addLayout(row(wake_label, Switch("wakeWord", "Wake word")))
        add(text("Keeps the microphone on. Listening for the name happens only on this PC.",
                 "font-size: 11px; color: rgba(255,255,255,0.65);", wrap=True))
        panel.column.addSpacing(8)
        begin = button("Wake up", app.begin, "main")
        begin.setDefault(True)
        add(begin)
        name.returnPressed.connect(app.begin)

        line = QHBoxLayout(self)
        line.addLayout(left, 1)
        line.addWidget(panel, 0, Qt.AlignmentFlag.AlignVCenter)


class MainWindow(QMainWindow):
    def __init__(self, app):
        super().__init__()
        self.app = app
        self.setStyleSheet(STYLE)
        self.setMinimumSize(1000, 680)
        self.resize(1120, 740)
        self.rebuild()

    def rebuild(self):
        page = Backdrop(self.app.state)
        line = QHBoxLayout(page)
        line.setContentsMargins(18, 18, 18, 18)
        if settings.get("onboarded"):
            line.addWidget(ConversationPanel(self.app))
            line.addWidget(Stage(self.app), 1)
            line.addWidget(SettingsPanel(self.app))
        else:
            line.addWidget(Onboarding(self.app))
        self.setCentralWidget(page)
        self.rename()

    def rename(self):
        self.setWindowTitle(settings.name())

    def closeEvent(self, event):
        event.ignore()  # she stays in the notification area
        self.hide()

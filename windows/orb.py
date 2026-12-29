"""The orb, its captions, and the pop-up that floats above other apps."""
import math, re, sys
from PySide6.QtCore import QEasingCurve, QElapsedTimer, QPoint, QPropertyAnimation, QRect, Qt, QTimer
from PySide6.QtGui import QColor, QCursor, QGuiApplication, QPainter, QSurfaceFormat, QVector4D
from PySide6.QtOpenGL import QOpenGLShader, QOpenGLShaderProgram, QOpenGLVertexArrayObject
from PySide6.QtOpenGLWidgets import QOpenGLWidget
from PySide6.QtWidgets import QGraphicsOpacityEffect, QLabel, QVBoxLayout, QWidget
import log, manner, settings, wave
from orbshader import FRAGMENT, VERTEX

LABELS = {"listening": "Listening", "thinking": "Working", "speaking": "Speaking", "asking": "Needs your OK", "idle": "Ready"}
TINTS = {"thinking": (1, 0.46, 0.10), "speaking": (0.12, 0.70, 1), "listening": (0.05, 0.85, 0.80), "asking": (1, 0.12, 0.16), "idle": (0.10, 0.50, 0.95)}


PRESETS = [("Violet", "8A5CFF"), ("Rose", "FF4F8B"), ("Crimson", "FF3040"), ("Emerald", "20E08A"), ("White", "FFFFFF")]


def _is_alone():
    if sys.platform != "win32":  # only when it is tested on a Mac
        return False
    import win
    return win.untouched() > 120


def tint(hex):
    """Light for the shader, or None for the original colours. Only hue and saturation count: a dark choice would make
    the orb invisible."""
    if not re.fullmatch(r"[0-9A-Fa-f]{6}", hex):
        return None
    light = [(int(hex[i:i + 2], 16) / 255) ** 2.2 for i in (0, 2, 4)]
    top = max(light)
    return tuple(c / top * 0.95 for c in light) if top > 0.0001 else (0.95, 0.95, 0.95)


def phase_tint(phase):
    """The user's colour replaces every one except working, which stays amber, and asking, which stays red."""
    return (phase not in ("thinking", "asking") and tint(settings.get("orbColor"))) or TINTS[phase]


def phase_color(phase):
    return QColor.fromRgbF(*(c * 0.7 + 0.3 for c in phase_tint(phase)))


def status(state):
    return ("Deep dive" if state.is_deep and state.phase == "thinking" else LABELS[state.phase]) + (" · private" if state.is_private else "")


class Layout:
    """Where the pop-up window goes so that its orb lands on the chosen spot, with the words above or below."""
    WIDTH, CAPTION = 460, 150

    def __init__(self, x, y, orb, area):
        self.orb = orb  # its diameter
        cx = area.x() + orb / 2 + x * max(0, area.width() - orb)
        cy = area.y() + area.height() - orb / 2 - y * max(0, area.height() - orb)
        left = max(area.x(), min(cx - self.WIDTH / 2, area.x() + area.width() - self.WIDTH))
        self.shift = round(cx - left - self.WIDTH / 2)  # from the middle of the window, near the sides of the screen
        self.is_caption_above = area.y() + area.height() - cy - orb / 2 < 120
        self.top = self.CAPTION if self.is_caption_above else 0  # of the orb, inside the window
        self.frame = QRect(round(left), round(cy - orb / 2 - self.top), self.WIDTH, orb + self.CAPTION)

    def centre(self, corner):
        """The orb's centre when the window's corner is there."""
        return QPoint(corner.x() + self.WIDTH // 2 + self.shift, corner.y() + self.top + self.orb // 2)

    @staticmethod
    def place(centre, orb, area):
        fraction = lambda value, length: max(0.0, min(1.0, (value - orb / 2) / (length - orb))) if length > orb else 0.5
        return fraction(centre.x() - area.x(), area.width()), fraction(area.y() + area.height() - centre.y(), area.height())


def surface_format():
    form = QSurfaceFormat()
    form.setVersion(3, 3)
    form.setProfile(QSurfaceFormat.OpenGLContextProfile.CoreProfile)
    form.setAlphaBufferSize(8)
    return form


def reduce_motion():
    if sys.platform != "win32":
        return False
    import ctypes
    animated = ctypes.c_int(1)
    ctypes.windll.user32.SystemParametersInfoW(0x1042, 0, ctypes.byref(animated), 0)  # SPI_GETCLIENTAREAANIMATION
    return not animated.value


def compile_orb():
    """Needs a current OpenGL context. Returns None if the graphics driver cannot run it."""
    program = QOpenGLShaderProgram()
    ok = (program.addShaderFromSourceCode(QOpenGLShader.ShaderTypeBit.Vertex, VERTEX)
          and program.addShaderFromSourceCode(QOpenGLShader.ShaderTypeBit.Fragment, FRAGMENT) and program.link())
    if not ok:
        log.add("the orb can't be drawn")
    return program if ok else None


class Orb(QOpenGLWidget):
    """Everything eases towards its target, so state changes flow into each other."""
    def __init__(self, state, on_click, always_shown=False):
        super().__init__()
        self.state, self.on_click, self.always_shown = state, on_click, always_shown
        self.setFormat(surface_format())
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self._program = self._vertices = None
        self._time = self._spin = self._energy = self._appear = 0.0
        self._speed = 0.6
        self._tint = phase_tint("idle")
        self._clock = QElapsedTimer()
        self._timer = QTimer(self, timeout=self._tick)
        self._timer.setTimerType(Qt.TimerType.PreciseTimer)

    def showEvent(self, event):
        super().showEvent(event)
        self._still = reduce_motion()
        self._clock.start()
        self._timer.start(16)

    def hideEvent(self, event):
        self._timer.stop()
        super().hideEvent(event)

    def _tick(self):
        if self.window().isMinimized():
            return
        # The main window can stay open for hours, so idle at half the frame rate.
        is_calm = self.always_shown and self.state.phase == "idle"
        # Nobody is there to see it after two minutes without mouse and keys.
        self._timer.setInterval(200 if is_calm and _is_alone() else (33 if is_calm else 16) * (2 if settings.get("mode") == "eco" else 1))
        self._advance(min(self._clock.restart() / 1000, 0.05))
        self.update()

    def _advance(self, dt):
        ease = lambda value, target, rate: value + (target - value) * (1 - math.exp(-dt * rate))
        phase, shown, pace = self.state.phase, self.always_shown or self.state.visible, 0.1 if self._still else 1.0
        self._appear = ease(self._appear, float(shown), 3.2 if shown else 4.5)
        self._speed = ease(self._speed, {"thinking": 2.6, "idle": 0.6}.get(phase, 1.0), 2.5)
        target = (0.42 + 0.14 * math.sin(self._time * 3.1) if phase == "thinking" else
                  (1 if self.state.is_confirming else 0.3 + 0.1 * math.sin(self._time * 2)) if phase == "asking" else
                  0.18 if phase == "idle" else 0.2 + 0.8 * self.state.level)
        self._energy = ease(self._energy, target, 18 if target > self._energy else 6)  # quick to flare, slow to fade
        self._time += dt * pace * (1 + self._energy * 0.6)
        self._spin += dt * pace * (self._speed + (1 - self._appear) * 5)  # whirls into place as it opens
        self._tint = tuple(ease(a, b, 4) for a, b in zip(self._tint, phase_tint(phase)))

    def initializeGL(self):
        self._program = compile_orb()
        self._vertices = QOpenGLVertexArrayObject(self)
        self._vertices.create()

    def paintGL(self):
        gl = self.context().functions()
        gl.glClearColor(0, 0, 0, 0)
        gl.glClear(0x4000)  # GL_COLOR_BUFFER_BIT
        if not self._program:  # a plain disc when the graphics driver is too old
            painter = QPainter(self)
            painter.setRenderHint(QPainter.RenderHint.Antialiasing)
            painter.setPen(Qt.PenStyle.NoPen)
            painter.setBrush(phase_color(self.state.phase))
            painter.setOpacity(self._appear)
            painter.drawEllipse(self.rect().center(), self.width() // 4, self.width() // 4)
            return
        gl.glDisable(0x0BE2)  # GL_BLEND: the shader's colours already include their transparency
        self._program.bind()
        self._program.setUniformValue(self._program.uniformLocation("motion"), QVector4D(self._time, self._spin, self._energy, self._appear))
        self._program.setUniformValue(self._program.uniformLocation("color"), QVector4D(*self._tint, 1))
        self._vertices.bind()
        gl.glDrawArrays(0x0004, 0, 3)  # GL_TRIANGLES
        self._vertices.release()
        self._program.release()

    def mouseReleaseEvent(self, event):
        offset = event.position() - self.rect().center().toPointF()
        if math.hypot(offset.x(), offset.y()) < self.width() * 0.36:
            self.on_click()


class Caption(QWidget):
    """What is being said, and what the assistant is doing. The words flow in one by one."""
    def __init__(self, state, backed):
        super().__init__()
        self.state, self.backed, self._shown, self._count, self._height = state, backed, None, 0, 0
        self._size = 15
        self.is_above = False  # keeps the words next to an orb below them
        self.phase, self.text = QLabel(), QLabel()
        for label in (self.phase, self.text):
            label.setAlignment(Qt.AlignmentFlag.AlignHCenter | Qt.AlignmentFlag.AlignTop)
            label.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self.text.setTextFormat(Qt.TextFormat.PlainText)
        self.text.setWordWrap(True)
        self.text.setStyleSheet("font-size: 15px; font-weight: 500; color: white;")
        self.setAttribute(Qt.WidgetAttribute.WA_TransparentForMouseEvents)
        self._layout = QVBoxLayout(self)
        self._layout.setContentsMargins(26, 14, 26, 14)
        self._layout.setSpacing(7)
        self._layout.addWidget(self.phase)
        self.wave = wave.Wave(state, phase_color) if backed else None  # only in the pop-up
        if self.wave:
            self.wave.hide()
            self._layout.addWidget(self.wave)
        self._layout.addWidget(self.text)
        self._layout.addStretch()
        fade = QGraphicsOpacityEffect(self.text)
        self.text.setGraphicsEffect(fade)
        self._fade = QPropertyAnimation(fade, b"opacity", self, duration=300, startValue=0.0, endValue=1.0)
        self._fade.setEasingCurve(QEasingCurve.Type.OutCubic)
        self._flow = QTimer(self, timeout=self._next_word)
        state.changed.connect(self._refresh)
        self._refresh()

    def _refresh(self):
        self.phase.setText(status(self.state).upper())
        self.phase.setStyleSheet(f"font: 600 10px 'Cascadia Mono', Consolas, monospace; letter-spacing: 4px; "
                                 f"color: {phase_color(self.state.phase).name()};")
        if self.wave:
            self.wave.setVisible(wave.is_shown(self.state.phase, self.state.visible, reduce_motion()))
        if self._shown != self.state.caption_id:
            self._shown, self._count = self.state.caption_id, 0
            self._fade.stop()
            self._fade.start()
        if reduce_motion() or self.state.phase == "asking":
            self._count = len(self.state.caption)
        # Speech runs at about three words a second; the words keep just ahead of it.
        self._flow.setInterval(int(290 / manner.speed()) if self.state.phase == "speaking" else 65)
        if not self._flow.isActive():
            self._flow.start()
            self._next_word()

    def _next_word(self):
        caption = self.state.caption
        is_asking = self.state.phase == "asking"
        if is_asking and self.state.is_confirming:
            caption = caption.rsplit("\n", 1)[0] + "\nKeep holding…"
        words = [m.end() for m in re.finditer(r"\S{1,20}", caption)]
        self._count = min(self._count + 1, len(words))
        if self._count == len(words):
            self._flow.stop()
        shown = caption[:words[self._count - 1]] if self._count else ""
        # shortcut: long answers show only their end here; the main window has the full text.
        if len(shown) > 170 and not is_asking:
            shown = "…" + shown[-170:].split(" ", 1)[-1]
        shown = re.sub(r"(\S{20})", "\\1\u200b", shown)  # lets a long path break across lines
        size = 12 if is_asking else 15  # the whole question has to fit, with the command
        if shown != self.text.text() or size != self._size:
            self._size = size
            self.text.setStyleSheet(f"font-size: {size}px; font-weight: 500; color: white;")
            self.text.setText(shown)
        self.settle()

    def settle(self):
        words = 7 + self.text.heightForWidth(self.width() - 52) if self.text.text() else 0
        self._height = min(self.height(), 28 + self.phase.sizeHint().height() + words + (self.wave.height() + 7 if self.wave and not self.wave.isHidden() else 0))
        self._layout.setContentsMargins(26, 14 + (self.height() - self._height if self.is_above else 0), 26, 14)
        self.update()

    def resizeEvent(self, event):
        self.settle()

    def paintEvent(self, event):
        height = self._height
        if self.backed:  # a soft shadow keeps the words readable over any window
            painter = QPainter(self)
            painter.setRenderHint(QPainter.RenderHint.Antialiasing)
            painter.setPen(Qt.PenStyle.NoPen)
            top = self.height() - height if self.is_above else 0
            painter.setBrush(QColor(3, 5, 9, 14))
            for inset in range(20):
                painter.drawRoundedRect(inset, top + inset, self.width() - 2 * inset, height - 2 * inset, 30 - inset, 30 - inset)


class PopUp(QWidget):
    """Floats above every app without taking keyboard focus. The orb can be dragged to a new spot."""
    def __init__(self, state, on_stop):
        flags = Qt.WindowType
        super().__init__(None, flags.Tool | flags.FramelessWindowHint | flags.WindowStaysOnTopHint
                         | flags.WindowDoesNotAcceptFocus | flags.NoDropShadowWindowHint)
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground)
        self.setAttribute(Qt.WidgetAttribute.WA_ShowWithoutActivating)
        self.state = state
        self.is_dragging, self._grab, self._layout = False, None, None
        self.orb = Orb(state, on_stop)
        self.orb.setParent(self)
        self.orb.setAccessibleName("Stop")
        self.orb.installEventFilter(self)
        self.caption = Caption(state, backed=True)
        self.caption.setParent(self)
        self.caption.setStyleSheet("font-family: 'Segoe UI Variable Text', 'Segoe UI', sans-serif;")
        state.changed.connect(lambda: self.caption.setVisible(state.visible))  # the orb folds itself away

    @property
    def is_busy(self):
        return self.is_dragging

    def present(self):
        if not self.is_dragging:
            screen = QGuiApplication.screenAt(QCursor.pos()) or QGuiApplication.primaryScreen()
            self._arrange(Layout(settings.get("orbX"), settings.get("orbY"), round(320 * settings.get("orbSize")), screen.availableGeometry()))
        self.show()
        self.raise_()

    def _arrange(self, layout):
        self._layout = layout
        self.setFixedSize(layout.frame.size())
        self.move(layout.frame.topLeft())
        middle = layout.WIDTH // 2 + layout.shift
        self.orb.setGeometry(middle - layout.orb // 2, layout.top, layout.orb, layout.orb)
        left = 15 if abs(layout.shift) < 60 else 0 if layout.shift < 0 else 30  # leans towards an orb at the side
        self.caption.is_above = layout.is_caption_above
        self.caption.setGeometry(left, 0 if layout.is_caption_above else layout.orb - 12, 430, layout.CAPTION + 12)
        self.caption.raise_()

    def hideEvent(self, event):
        self.is_dragging, self._grab = False, None  # no release arrives once it is hidden

    def eventFilter(self, orb, event):
        kind = event.type()
        if kind == event.Type.MouseButtonPress:
            self._grab = event.globalPosition().toPoint(), self.pos()
        elif kind == event.Type.MouseMove and self._grab:
            moved = event.globalPosition().toPoint() - self._grab[0]
            self.is_dragging = self.is_dragging or moved.manhattanLength() > 6
            if self.is_dragging:
                self.move(self._grab[1] + moved)
        elif kind == event.Type.MouseButtonRelease:
            self._grab = None
            if self.is_dragging:
                self.is_dragging = False
                centre = self._layout.centre(self.pos())
                area = (QGuiApplication.screenAt(centre) or self.screen()).availableGeometry()
                x, y = Layout.place(centre, self._layout.orb, area)
                settings.put("orbX", x)
                settings.put("orbY", y)
                self._arrange(Layout(x, y, self._layout.orb, area))
                return True  # so that a drag doesn't also count as a click
        return False

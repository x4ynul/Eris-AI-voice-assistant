"""The orb, its captions, and the pop-up that floats above other apps."""
import math, sys
from PySide6.QtCore import QEasingCurve, QElapsedTimer, QPropertyAnimation, Qt, QTimer
from PySide6.QtGui import QColor, QCursor, QGuiApplication, QPainter, QSurfaceFormat, QVector4D
from PySide6.QtOpenGL import QOpenGLShader, QOpenGLShaderProgram, QOpenGLVertexArrayObject
from PySide6.QtOpenGLWidgets import QOpenGLWidget
from PySide6.QtWidgets import QGraphicsOpacityEffect, QLabel, QVBoxLayout, QWidget
from orbshader import FRAGMENT, VERTEX

LABELS = {"listening": "Listening", "thinking": "Working", "speaking": "Speaking", "idle": "Ready"}
TINTS = {"thinking": (1, 0.46, 0.10), "speaking": (0.12, 0.70, 1), "listening": (0.05, 0.85, 0.80), "idle": (0.10, 0.50, 0.95)}


def phase_color(phase):
    return QColor.fromRgbF(*(c * 0.7 + 0.3 for c in TINTS[phase]))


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
        print("orb:", program.log(), file=sys.stderr)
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
        self._tint = TINTS["idle"]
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
        self._timer.setInterval(33 if self.always_shown and self.state.phase == "idle" else 16)
        self._advance(min(self._clock.restart() / 1000, 0.05))
        self.update()

    def _advance(self, dt):
        ease = lambda value, target, rate: value + (target - value) * (1 - math.exp(-dt * rate))
        phase, shown, pace = self.state.phase, self.always_shown or self.state.visible, 0.1 if self._still else 1.0
        self._appear = ease(self._appear, float(shown), 3.2 if shown else 4.5)
        self._speed = ease(self._speed, {"thinking": 2.6, "idle": 0.6}.get(phase, 1.0), 2.5)
        target = (0.42 + 0.14 * math.sin(self._time * 3.1) if phase == "thinking" else
                  0.18 if phase == "idle" else 0.2 + 0.8 * self.state.level)
        self._energy = ease(self._energy, target, 18 if target > self._energy else 6)  # quick to flare, slow to fade
        self._time += dt * pace * (1 + self._energy * 0.6)
        self._spin += dt * pace * (self._speed + (1 - self._appear) * 5)  # whirls into place as it opens
        self._tint = tuple(ease(a, b, 4) for a, b in zip(self._tint, TINTS[phase]))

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
    """What is being said, and what the assistant is doing. New words fade in."""
    def __init__(self, state, backed):
        super().__init__()
        self.state, self.backed, self._shown = state, backed, None
        self.phase, self.text = QLabel(), QLabel()
        for label in (self.phase, self.text):
            label.setAlignment(Qt.AlignmentFlag.AlignHCenter | Qt.AlignmentFlag.AlignTop)
        self.text.setTextFormat(Qt.TextFormat.PlainText)
        self.text.setWordWrap(True)
        self.text.setStyleSheet("font-size: 15px; font-weight: 500; color: white;")
        layout = QVBoxLayout(self)
        layout.setContentsMargins(26, 14, 26, 16)
        layout.setSpacing(7)
        layout.addWidget(self.phase)
        layout.addWidget(self.text)
        layout.addStretch()
        fade = QGraphicsOpacityEffect(self.text)
        self.text.setGraphicsEffect(fade)
        self._fade = QPropertyAnimation(fade, b"opacity", self, duration=350, startValue=0.0, endValue=1.0)
        self._fade.setEasingCurve(QEasingCurve.Type.OutCubic)
        state.changed.connect(self._refresh)
        self._refresh()

    def _refresh(self):
        self.phase.setText(LABELS[self.state.phase].upper())
        self.phase.setStyleSheet(f"font: 600 10px 'Cascadia Mono', Consolas, monospace; letter-spacing: 4px; "
                                 f"color: {phase_color(self.state.phase).name()};")
        # shortcut: long answers show only their end here; the main window has the full text.
        text = self.state.caption if len(self.state.caption) <= 170 else "…" + self.state.caption[-170:].split(" ", 1)[-1]
        self.text.setText(text)
        if self._shown != self.state.caption_id:
            self._shown = self.state.caption_id
            self._fade.stop()
            self._fade.start()
        self.update()

    def paintEvent(self, event):
        if self.backed:  # keeps the words readable over any window
            painter = QPainter(self)
            painter.setRenderHint(QPainter.RenderHint.Antialiasing)
            painter.setPen(Qt.PenStyle.NoPen)
            painter.setBrush(QColor(4, 8, 14, 215))
            height = min(self.height(), self.text.geometry().top() + self.text.heightForWidth(self.text.width()) + 16)
            painter.drawRoundedRect(0, 0, self.width(), height, 26, 26)


class PopUp(QWidget):
    """Floats above every app without taking keyboard focus."""
    def __init__(self, state, on_stop):
        flags = Qt.WindowType
        super().__init__(None, flags.Tool | flags.FramelessWindowHint | flags.WindowStaysOnTopHint
                         | flags.WindowDoesNotAcceptFocus | flags.NoDropShadowWindowHint)
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground)
        self.setAttribute(Qt.WidgetAttribute.WA_ShowWithoutActivating)
        self.setFixedSize(460, 480)
        self.state = state
        orb = Orb(state, on_stop)
        orb.setFixedSize(320, 320)
        self.caption = Caption(state, backed=True)
        self.caption.setFixedWidth(430)
        layout = QVBoxLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setSpacing(0)
        layout.addWidget(orb, 0, Qt.AlignmentFlag.AlignHCenter)
        layout.addWidget(self.caption, 1, Qt.AlignmentFlag.AlignHCenter)
        state.changed.connect(lambda: self.caption.setVisible(state.visible))  # the orb folds itself away

    def present(self):
        screen = QGuiApplication.screenAt(QCursor.pos()) or QGuiApplication.primaryScreen()
        area = screen.availableGeometry()
        self.move(area.center().x() - self.width() // 2, area.bottom() - self.height() - 12)
        self.show()
        self.raise_()

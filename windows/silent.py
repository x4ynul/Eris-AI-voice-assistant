"""Silent mode: a small button that is always there, and a pane at the top of the screen that shows the answers
instead of speaking them. The phrases that switch it are in wakeword.py."""
import math, time
from PySide6.QtCore import QEasingCurve, QPoint, QPointF, QRectF, Qt, QTimer
from PySide6.QtGui import QColor, QCursor, QGuiApplication, QPen, QRadialGradient
from PySide6.QtWidgets import QHBoxLayout, QLayout, QMenu, QWidget
import settings
from orb import phase_color, reduce_motion, status
from style import Button, Words, animate, column, draw_glass, faded, glide, painter_for, sheet, text, white

FLAGS = (Qt.WindowType.Tool | Qt.WindowType.FramelessWindowHint | Qt.WindowType.WindowStaysOnTopHint
         | Qt.WindowType.WindowDoesNotAcceptFocus | Qt.WindowType.NoDropShadowWindowHint)


def _screen():
    return QGuiApplication.screenAt(QCursor.pos()) or QGuiApplication.primaryScreen()


class Floating(QWidget):
    """Stays above every app without taking keyboard focus."""
    def __init__(self, state):
        super().__init__(None, FLAGS)
        self.setProperty("dark", True)  # it lies over anything
        self.setAttribute(Qt.WidgetAttribute.WA_TranslucentBackground)
        self.setAttribute(Qt.WidgetAttribute.WA_ShowWithoutActivating)
        self.state = state


class Pane(Floating):
    """The answer as text to scroll through."""
    WIDTH, TALLEST, EDGE = 480, 220, 16  # EDGE is room for the shadow

    def __init__(self, state, on_stop):
        super().__init__(state)
        self._shown, self._caption_id, self._home = False, None, QPoint()
        self.phase = text("")
        self.close_button = Button("Stop", on_stop, icon="cross", look="plain", size=(22, 22), color=lambda: white(0.8))
        self.words = Words(tallest=self.TALLEST)
        self.words.setAccessibleName("Answer")
        self.words.setFixedWidth(self.WIDTH - 32)
        self.words.setStyleSheet("font-size: 14px;")
        lines = column(self, 6, (self.EDGE + 18, self.EDGE + 10, self.EDGE + 14, self.EDGE + 14))
        lines.setSizeConstraint(QLayout.SizeConstraint.SetFixedSize)  # as tall as the words need
        lines.addStrut(self.WIDTH - 32)  # as wide without words
        top = QHBoxLayout()
        top.addSpacing(16)
        top.addWidget(self.phase, 1)
        top.addWidget(self.close_button)
        lines.addLayout(top)
        lines.addWidget(self.words)
        self._motion = animate(self, self._slide, 380)
        state.changed.connect(self._refresh)
        self._refresh()

    @property
    def is_busy(self):
        """It must not leave while the pointer is over the words."""
        edge = self.EDGE
        return self.isVisible() and self.frameGeometry().adjusted(edge, edge, -edge, -edge).contains(QCursor.pos())

    def present(self):
        self.setStyleSheet(sheet(is_dark=True))
        area = _screen().availableGeometry()
        self._home = QPoint(area.center().x() - (self.WIDTH + 2 * self.EDGE) // 2, area.y() - self.EDGE + 8)
        self._shown = False
        self._slide(0.0)
        self.show()
        self.raise_()
        self._refresh()

    def _slide(self, value):
        self._at = value
        self.setWindowOpacity(value)
        self.move(self._home + QPoint(0, round(-40 * (1 - value))))

    def _refresh(self):
        state = self.state
        self.phase.setText(settings.name() if state.phase == "speaking" else status(state))
        self.phase.setStyleSheet(f"font-size: 12px; font-weight: 600; color: {phase_color(state.phase).name()};")
        self.close_button.change(label="Close" if state.phase == "idle" else "Don't allow" if state.phase == "asking" else "Stop")
        caption = state.caption
        if state.is_confirming:
            caption = caption.rsplit("\n", 1)[0] + "\nKeep holding…"
        if caption != self.words.toPlainText():
            bar = self.words.verticalScrollBar()
            at = bar.value() if state.caption_id == self._caption_id else 0  # a new answer starts at its beginning
            self.words.setPlainText(caption)
            bar.setValue(at)
        self._caption_id = state.caption_id
        self.words.setVisible(bool(state.caption))
        if self.isVisible() and state.visible != self._shown:
            self._shown = state.visible
            glide(self._motion, self._at, float(state.visible))
        self.update()

    def paintEvent(self, event):
        p, edge = painter_for(self), self.EDGE
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(QColor(0, 0, 0, 5))
        for inset in range(edge):
            p.drawRoundedRect(self.rect().adjusted(inset, inset, -inset, -inset), 22 + edge - inset, 22 + edge - inset)
        area = QRectF(self.rect()).adjusted(edge, edge, -edge, -edge)
        p.setBrush(QColor(8, 9, 13, 240))
        p.drawRoundedRect(area, 22, 22)
        draw_glass(p, area, 22)
        color = phase_color(self.state.phase)
        dot = QPointF(edge + 23, self.phase.geometry().center().y() + 1)
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(faded(color, 0.25))
        p.drawEllipse(dot, 6.5, 6.5)
        p.setBrush(color)
        p.drawEllipse(dot, 3.5, 3.5)


class FloatingButton(Floating):
    """Always on screen. Click it to talk, drag it anywhere, and right-click it for more."""
    SIZE = 76  # of the window; the button itself is smaller, to leave room for its glow

    def __init__(self, state, on_click, actions):
        super().__init__(state)
        self.on_click, self._grab, self._is_dragging, self._is_over = on_click, None, False, False
        self.setFixedSize(self.SIZE, self.SIZE)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.menu = QMenu()
        for words, action in actions:
            self.menu.addAction(words, action)
        self._motion = animate(self, self._glide, 350, QEasingCurve.Type.OutQuint)
        self._pulse = QTimer(self, interval=33, timeout=self.update)
        state.changed.connect(self._refresh)
        qt = QGuiApplication.instance()  # unplugging a screen can leave it outside all of them
        again = lambda *_: QTimer.singleShot(500, lambda: self.isVisible() and self.present())
        for signal in (qt.screenAdded, qt.screenRemoved, qt.primaryScreenChanged):
            signal.connect(again)
        for screen in qt.screens():  # so can a new resolution or a moved taskbar
            screen.availableGeometryChanged.connect(again)
        qt.screenAdded.connect(lambda screen: screen.availableGeometryChanged.connect(again))
        self._refresh()

    def present(self):
        saved = next((s for s in QGuiApplication.screens() if s.name() == settings.get("silentScreen")), None)
        area = (saved or QGuiApplication.primaryScreen()).availableGeometry()
        self.move(self._spot(area, settings.get("silentX"), settings.get("silentY")))
        self.show()
        self.raise_()

    def _spot(self, area, x, y):
        """From the bottom left (0, 0) to the top right (1, 1), like the orb."""
        return QPoint(round(area.x() + x * (area.width() - self.SIZE)), round(area.y() + (1 - y) * (area.height() - self.SIZE)))

    def _refresh(self):
        is_active = self.state.phase != "idle"
        self.setAccessibleName(f"{settings.name()}, {status(self.state)}. Stop." if is_active else f"Talk to {settings.name()}")
        if is_active and self.isVisible() and not reduce_motion():
            if not self._pulse.isActive():
                self._pulse.start()
        else:
            self._pulse.stop()
        self.update()

    def showEvent(self, event):
        self._refresh()

    def hideEvent(self, event):
        self._pulse.stop()
        self._grab, self._is_dragging = None, False

    def enterEvent(self, event):
        self._is_over = True
        self.update()

    def leaveEvent(self, event):
        self._is_over = False
        self.update()

    def paintEvent(self, event):
        p, color, is_active = painter_for(self), phase_color(self.state.phase), self.state.phase != "idle"
        middle = QPointF(self.SIZE / 2, self.SIZE / 2)
        p.setOpacity(1 if is_active or self._is_over else 0.55)  # out of the way until it is needed
        p.setPen(Qt.PenStyle.NoPen)
        glow = QRadialGradient(middle, 38)
        glow.setColorAt(0.6, faded(color, 0.55) if is_active else QColor(0, 0, 0, 90))
        glow.setColorAt(1, QColor(0, 0, 0, 0))
        p.setBrush(glow)
        p.drawEllipse(middle, 38, 38)
        p.setBrush(QColor(13, 15, 20, 230))
        p.setPen(QPen(white(0.18), 1))
        p.drawEllipse(middle, 26, 26)
        p.setBrush(Qt.BrushStyle.NoBrush)
        p.setPen(QPen(faded(color, 0.9), 2.5))
        p.drawEllipse(middle, 14.5, 14.5)
        size = 13 * (0.86 + 0.14 * math.sin(time.monotonic() * 4.5)) if self._pulse.isActive() else 11
        core = QRadialGradient(middle, size)
        core.setColorAt(0, QColor("white"))
        core.setColorAt(0.5, color)
        core.setColorAt(1, faded(color, 0))
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(core)
        p.drawEllipse(middle, size, size)

    def contextMenuEvent(self, event):
        self.menu.popup(event.globalPos())
        self.menu.activateWindow()  # or a click elsewhere would not close it

    def mousePressEvent(self, event):
        if event.button() == Qt.MouseButton.LeftButton:
            self._motion.stop()
            self._grab = event.globalPosition().toPoint(), self.pos()

    def mouseMoveEvent(self, event):
        if self._grab:
            moved = event.globalPosition().toPoint() - self._grab[0]
            self._is_dragging = self._is_dragging or moved.manhattanLength() > 6
            if self._is_dragging:
                self.move(self._grab[1] + moved)

    def mouseReleaseEvent(self, event):
        if event.button() != Qt.MouseButton.LeftButton or not self._grab:
            return
        self._grab = None
        if not self._is_dragging:
            return self.on_click()
        self._is_dragging = False
        # It glides to the nearest side of the screen, where it covers as little as possible.
        middle = self.frameGeometry().center()
        screen = QGuiApplication.screenAt(middle) or self.screen()
        area = screen.availableGeometry()
        settings.put("silentScreen", screen.name())
        settings.put("silentX", 0.0 if middle.x() < area.center().x() else 1.0)
        settings.put("silentY", max(0.0, min(1.0, 1 - (self.y() - area.y()) / max(1, area.height() - self.SIZE))))
        self._from, self._to = self.pos(), self._spot(area, settings.get("silentX"), settings.get("silentY"))
        glide(self._motion, 0.0, 1.0)

    def _glide(self, value):
        self.move(self._from + (self._to - self._from) * value)

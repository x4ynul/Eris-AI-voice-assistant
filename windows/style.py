"""The look: dark glass, soft buttons and gentle motion, all following the orb's colour."""
import functools, html, math, re, sys
from PySide6.QtCore import QAbstractAnimation, QEasingCurve, QPointF, QRectF, QSize, Qt, QTimer, QVariantAnimation
from PySide6.QtGui import QColor, QFontMetricsF, QGuiApplication, QLinearGradient, QPainter, QPainterPath, QPen, QRadialGradient, QTextOption
from PySide6.QtWidgets import (QAbstractButton, QFrame, QHBoxLayout, QLabel, QLineEdit, QScrollArea, QSizePolicy, QSlider, QTextEdit,
                               QVBoxLayout, QWidget)
import settings
from orb import phase_color, reduce_motion, tint

WARNING = QColor(255, 115, 128)


# The two themes. Colours are written as they are on dark, and this turns them into those for light. The same as in Sources/Style.swift.
INK = (13, 18, 28)  # stands for white on light
SHEET = {"#11161f": "#ffffff", "#232c3a": "#e3e7ed", "#2a3442": "#c3cad4", "#e9edf2": "#5b6675", "color: white": "color: rgb(13,18,28)"}  # pop-ups, controls, edges, the slider's handle
light = False  # the window's theme
_lit = False  # that of the widget that is being painted: the orb, the map and pop-ups over other apps stay dark


def look_up():
    """Reads the theme from the setting, or from Windows. Says whether it has changed."""
    global light
    before, wanted, hints, themes = light, settings.get("appearance"), QGuiApplication.styleHints(), Qt.ColorScheme
    hints.setColorScheme({"light": themes.Light, "system": themes.Unknown}.get(wanted, themes.Dark))  # Unknown is the one of Windows. This also colours what Qt draws, such as menus
    light = wanted == "light" or wanted == "system" and hints.colorScheme() == themes.Light
    return light != before


def on_light(alpha):
    """Faint text needs more ink on light to stay readable."""
    return alpha if alpha < 0.4 else 0.6 + 0.4 * (alpha - 0.4) / 0.6


@functools.lru_cache(256)
def _darkened(red, green, blue):
    """Until text in it stands out from white, 8 to 1. Then it is still 4.5 to 1 on a tinted button in a pane."""
    part = lambda value: value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4
    while 1.05 / (0.2126 * part(red) + 0.7152 * part(green) + 0.0722 * part(blue) + 0.05) < 8:
        red, green, blue = red * 0.97, green * 0.97, blue * 0.97
    return red, green, blue


def readable(color, is_light=None):
    """A bright colour as it is on dark, and a darker shade of it on light."""
    if not (_lit if is_light is None else is_light):
        return color
    return QColor.fromRgbF(*_darkened(*color.getRgbF()[:3]), color.alphaF())


def themed(style, is_light):
    """A style sheet for one of the themes. ACCENT stands for the orb's colour."""
    style = style.replace("ACCENT", accent(is_light).name())
    if not is_light:
        return style
    for dark, bright in {**SHEET, WARNING.name(): readable(WARNING, True).name()}.items():
        style = style.replace(dark, bright)
    return re.sub(r"rgba\(255,255,255,([\d.]+)\)", lambda found: f"rgba({INK[0]},{INK[1]},{INK[2]},{on_light(float(found[1])):.3f})", style)


def dress(widget, style):
    """Gives a widget its style sheet, and remembers it for a change of theme."""
    widget.setProperty("written", style)
    widget.setStyleSheet(themed(clear(style), light and not widget.property("dark")))


def painting(widget):
    global _lit
    _lit = light
    while _lit and widget:
        _lit, widget = not widget.property("dark"), widget.parentWidget()


def accent(is_light=None):
    return readable(phase_color("idle") if tint(settings.get("orbColor")) else QColor(82, 224, 255), is_light)


def well():
    """Something sunk in, such as a row of choices."""
    return QColor(0, 0, 0, 18 if _lit else 77)


def raised():
    """Something that lies above the window."""
    return QColor(255, 255, 255) if _lit else QColor(13, 17, 23)


def asks_contrast():
    """Whether a contrast theme of Windows is on."""
    if sys.platform != "win32":
        return False
    import ctypes
    class HighContrast(ctypes.Structure):
        _fields_ = [("size", ctypes.c_uint), ("flags", ctypes.c_uint), ("scheme", ctypes.c_wchar_p)]
    asked = HighContrast(size=ctypes.sizeof(HighContrast))
    return bool(ctypes.windll.user32.SystemParametersInfoW(0x42, asked.size, ctypes.byref(asked), 0) and asked.flags & 1)  # SPI_GETHIGHCONTRAST


contrast = False  # MainWindow asks when it is shown


def white(alpha):
    """Text, lines and panes: white on dark, nearly black on light."""
    alpha = 1 if contrast and alpha >= 0.4 else min(1, alpha * (2.2 if contrast else 1))
    return QColor(*INK, round(on_light(alpha) * 255)) if _lit else QColor(255, 255, 255, round(alpha * 255))


def clear(style):
    """The same for colours in a style sheet."""
    return re.sub(r"color: rgba\(255,255,255,0\.[4-9]\d*\)", "color: white", style) if contrast else style


def faded(color, alpha):
    color = QColor(color)
    color.setAlphaF(alpha)
    return color


def css(color):
    return f"rgba({color.red()},{color.green()},{color.blue()},{color.alphaF():.3f})"


def sheet(is_dark=False):
    is_light = light and not is_dark
    a = accent(is_light)
    return themed(f"""
* {{ font-family: 'Segoe UI Variable Text', 'Segoe UI', sans-serif; font-size: 13px; color: rgba(255,255,255,0.9); }}
QLabel, QScrollArea, QTextEdit, #clear {{ background: transparent; border: none; }}
QToolTip {{ background: #11161f; color: white; border: 1px solid #2a3442; padding: 4px; }}
QLineEdit {{ background: rgba(255,255,255,0.05); border: 1px solid transparent; border-radius: 9px; padding: 6px 10px;
  selection-background-color: {css(faded(a, 0.4))}; }}
QLineEdit:focus {{ background: rgba(255,255,255,0.1); border-color: {css(faded(a, 0.6))}; }}
QLineEdit#ask, QLineEdit#ask:focus {{ background: transparent; border: none; font-size: 14px; padding: 0 4px; }}
QSlider::groove:horizontal {{ height: 4px; border-radius: 2px; background: rgba(255,255,255,0.13); }}
QSlider::sub-page:horizontal {{ background: {css(faded(a, 0.75))}; border-radius: 2px; }}
QSlider::handle:horizontal {{ width: 16px; height: 16px; margin: -6px 0; border-radius: 8px; background: #e9edf2; }}
QSlider::handle:horizontal:focus {{ background: {a.name()}; }}
#value, #ready {{ color: {a.name()}; }}
#said {{ background: {css(faded(a, 0.17))}; border-radius: 14px; }}
QScrollBar:vertical {{ width: 5px; background: transparent; }}
QScrollBar::handle:vertical {{ background: rgba(255,255,255,0.16); border-radius: 2px; min-height: 30px; }}
QScrollBar::add-line, QScrollBar::sub-line, QScrollBar::add-page, QScrollBar::sub-page {{ background: none; height: 0; }}
QCheckBox:focus, QComboBox:focus, QPlainTextEdit:focus {{ border: 1px solid {css(faded(a, 0.6))}; }}
""" + ("#card, QLineEdit { border: 1px solid rgba(255,255,255,0.5); }" if contrast else "") + ("QLineEdit { placeholder-text-color: rgba(255,255,255,0.4); }" if is_light else "QMenu { background: #11161f; }" if light else ""), is_light)


# Motion

def animate(owner, step, duration=300, curve=QEasingCurve.Type.OutCubic):
    """An animation that calls step(value). Start it with glide()."""
    motion = QVariantAnimation(owner, duration=duration)
    motion.setEasingCurve(curve)
    motion.valueChanged.connect(step)
    return motion


def glide(motion, start, end):
    motion.stop()
    if start == end:
        return
    motion.setStartValue(start)
    motion.setEndValue(end)
    motion.start()
    if reduce_motion():
        motion.setCurrentTime(motion.duration())


def is_moving(motion):
    return motion.state() == QAbstractAnimation.State.Running


# Small pictures, drawn here so that they look the same on every version of Windows

def draw_icon(p, name, area, color):
    """Drawn on a 20 by 20 grid."""
    p.save()
    p.translate(area.center())
    p.scale(area.width() / 20, area.height() / 20)
    p.translate(-10, -10)
    p.setPen(QPen(color, 1.6, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap, Qt.PenJoinStyle.RoundJoin))
    p.setBrush(Qt.BrushStyle.NoBrush)
    line = lambda *points: p.drawPolyline([QPointF(*point) for point in points])
    if name == "graph":
        line((5, 5), (15, 6), (9, 15), (5, 5))
        p.setBrush(color)
        for x, y in [(5, 5), (15, 6), (9, 15)]:
            p.drawEllipse(QPointF(x, y), 1.8, 1.8)
    elif name == "chat":
        bubble = QPainterPath()
        bubble.addRoundedRect(QRectF(3, 4, 14, 10), 3, 3)
        p.drawPath(bubble)
        line((7, 14), (7, 17), (10.5, 14))
        line((6.5, 7.6), (13.5, 7.6))
        line((6.5, 10.4), (11, 10.4))
    elif name == "clock":
        p.drawEllipse(QPointF(10, 10), 7, 7)
        line((10, 5.8), (10, 10), (13, 11.8))
    elif name == "search":
        p.drawEllipse(QPointF(8.8, 8.8), 5, 5)
        line((12.5, 12.5), (16.5, 16.5))
    elif name == "list":
        for y in (5, 10, 15):
            line((3.5, y), (3.6, y))
            line((7, y), (16.5, y))
    elif name == "sliders":
        for y, x in [(5, 13), (10, 7), (15, 12)]:
            line((3, y), (x - 2, y))
            line((x + 2, y), (17, y))
            p.drawEllipse(QPointF(x, y), 1.9, 1.9)
    elif name == "pencil":
        line((10, 4), (5, 4), (4, 5), (4, 15), (5, 16), (15, 16), (16, 15), (16, 10))
        line((8, 12), (8.6, 9.4), (15, 3), (17, 5), (10.6, 11.4), (8, 12))
    elif name == "pane":
        p.drawRoundedRect(QRectF(2.5, 4, 15, 12), 2.5, 2.5)
        p.setBrush(color)
        p.drawRoundedRect(QRectF(5, 6.5, 10, 2.5), 1, 1)
    elif name == "eye":  # crossed out
        eye = QPainterPath(QPointF(2.5, 10))
        eye.quadTo(QPointF(10, 1.5), QPointF(17.5, 10))
        eye.quadTo(QPointF(10, 18.5), QPointF(2.5, 10))
        p.drawPath(eye)
        p.drawEllipse(QPointF(10, 10), 2.2, 2.2)
        line((4, 16.5), (16, 3.5))
    elif name == "cross":
        line((6, 6), (14, 14))
        line((14, 6), (6, 14))
    elif name == "mic":
        p.setBrush(color)
        p.drawRoundedRect(QRectF(8, 3, 4, 8), 2, 2)
        p.setBrush(Qt.BrushStyle.NoBrush)
        p.drawArc(QRectF(5, 5, 10, 9), 180 * 16, 180 * 16)
        line((10, 14), (10, 17))
        line((7.5, 17), (12.5, 17))
    elif name == "stop":
        p.setBrush(color)
        p.drawRoundedRect(QRectF(6, 6, 8, 8), 1, 1)
    elif name == "up":
        line((10, 16), (10, 4.5))
        line((5.5, 9), (10, 4.5), (14.5, 9))
    elif name == "wand":
        line((4, 16), (12.5, 7.5))
        for x, y in ((15.5, 4.5), (8, 4), (16, 11)):
            line((x - 1.7, y), (x + 1.7, y))
            line((x, y - 1.7), (x, y + 1.7))
    elif name == "sparkle":
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(color)
        for x, y, r in [(8.5, 11, 7), (15.5, 4.5, 3.5)]:
            star = QPainterPath(QPointF(x, y - r))
            for dx, dy in [(r, 0), (0, r), (-r, 0), (0, -r)]:
                star.quadTo(QPointF(x, y), QPointF(x + dx, y + dy))
            p.drawPath(star)
    p.restore()


# Parts

def painter_for(widget):
    painting(widget)
    p = QPainter(widget)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)
    return p


def draw_glass(p, area, radius, strength=1.0):
    """A soft pane of dark glass, lit from above."""
    fill, edge = (QLinearGradient(area.topLeft(), area.bottomLeft()) for _ in range(2))
    fill.setColorAt(0, white(0.075 * strength))
    fill.setColorAt(1, white(0.03 * strength))
    edge.setColorAt(0, white(0.2 * strength))
    edge.setColorAt(1, white(0.4 if contrast else 0.04))
    p.setBrush(fill)
    p.setPen(QPen(edge, 1))
    p.drawRoundedRect(area.adjusted(0.5, 0.5, -0.5, -0.5), radius, radius)


class Glass(QWidget):
    def __init__(self, radius=24, strength=1.0):
        super().__init__()
        self.radius, self.strength = radius, strength

    def paintEvent(self, event):
        draw_glass(painter_for(self), QRectF(self.rect()), self.radius, self.strength)


class Button(QAbstractButton):
    """Brightens under the pointer and gives a little when pressed. Looks: "glass", "tint" or "solid"."""
    def __init__(self, label, action=None, words="", icon="", look="tint", size=None, color=accent, hint="", checkable=False):
        super().__init__()
        self.words, self.icon_name, self.look, self.color, self._fixed = words, icon, look, color, size
        self._glow = 0.0
        self._motion = animate(self, self._set_glow, 160)
        self.setCheckable(checkable)
        self.setText(label)  # for screen readers; paintEvent draws `words`
        self.setAccessibleName(label)
        self.setToolTip(hint or ("" if words else label))
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setSizePolicy(QSizePolicy.Policy.Fixed, QSizePolicy.Policy.Fixed)
        if action:
            self.clicked.connect(lambda: action())

    def _set_glow(self, value):
        self._glow = value
        self.update()

    def _font(self):
        font = self.font()
        font.setPixelSize(14 if self.look == "solid" and self.words else 12)
        font.setWeight(font.Weight.DemiBold if self.look == "solid" else font.Weight.Medium)
        return font

    def sizeHint(self):
        if self._fixed:
            return QSize(*self._fixed)
        width = QFontMetricsF(self._font()).horizontalAdvance(self.words) + 22 + (19 if self.icon_name else 0)
        return QSize(math.ceil(width), 26)

    def change(self, words=None, icon=None, label=None, color=None):
        self.words = self.words if words is None else words
        self.icon_name = self.icon_name if icon is None else icon
        self.color = color or self.color
        if label:
            self.setText(label)
            self.setAccessibleName(label)
            self.setToolTip(label)
        self.updateGeometry()
        self.update()

    def enterEvent(self, event):
        if self.isEnabled():
            glide(self._motion, self._glow, 1.0)

    def leaveEvent(self, event):
        glide(self._motion, self._glow, 0.0)

    def paintEvent(self, event):
        p = painter_for(self)
        if not self.isEnabled():
            p.setOpacity(0.35)
        area, color = QRectF(self.rect()).adjusted(1, 1, -1, -1), readable(self.color())
        if self.isDown():
            p.translate(area.center())
            p.scale(0.95, 0.95)
            p.translate(-area.center())
        radius = min(area.height() / 2, area.width() / 2)
        is_on = self.isChecked()
        ink = color
        if self.look == "solid":
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(color.lighter(round(100 + 14 * self._glow)))
            p.drawRoundedRect(area, radius, radius)
            ink = QColor(255, 255, 255) if _lit else QColor(0, 0, 0)
        elif self.look == "glass":
            draw_glass(p, area, radius, (1.5 if is_on else 0.8) + self._glow * 0.6)
            ink = color if is_on else white(0.7 + 0.25 * self._glow)
        elif self.look == "tint":
            is_lit = is_on or not self.isCheckable()
            p.setPen(QPen(faded(color, 0.55), 1) if is_on else Qt.PenStyle.NoPen)
            p.setBrush(faded(color, 0.14 + 0.1 * self._glow) if is_lit else white(0.05 + 0.06 * self._glow))
            p.drawRoundedRect(area, radius, radius)
            ink = color if is_lit else white(0.65 + 0.25 * self._glow)
        else:  # only the picture
            ink = faded(color, 0.75 + 0.25 * self._glow)
        if self.hasFocus():
            p.setPen(QPen(white(0.8), 1.2))
            p.setBrush(Qt.BrushStyle.NoBrush)
            p.drawRoundedRect(area, radius, radius)
        side = 17 if self.look != "tint" else 13
        if not self.words:
            return draw_icon(p, self.icon_name, QRectF(area.center().x() - side / 2, area.center().y() - side / 2, side, side), ink)
        if self.icon_name:
            draw_icon(p, self.icon_name, QRectF(area.left() + 10, area.center().y() - side / 2, side, side), ink)
            area.setLeft(area.left() + 19)
        p.setFont(self._font())
        p.setPen(ink)
        p.drawText(area, Qt.AlignmentFlag.AlignCenter, self.words)


class Segments(QWidget):
    """A row of choices with a highlight that slides to the chosen one."""
    class Option(QAbstractButton):
        def __init__(self, words):
            super().__init__()
            self.setText(words)
            self.setAccessibleName(words)
            self.setCheckable(True)
            self.setAutoExclusive(True)
            self.setCursor(Qt.CursorShape.PointingHandCursor)
            self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
            self.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Fixed)

        def sizeHint(self):
            return QSize(60, 28)

        def paintEvent(self, event):
            p, font = painter_for(self), self.font()
            font.setPixelSize(12)
            font.setWeight(font.Weight.DemiBold if self.isChecked() else font.Weight.Normal)
            while QFontMetricsF(font).horizontalAdvance(self.text()) > self.width() - 6 and font.pixelSize() > 9:
                font.setPixelSize(font.pixelSize() - 1)
            p.setFont(font)
            p.setPen(white(1 if self.isChecked() or self.underMouse() else 0.62))
            p.drawText(self.rect(), Qt.AlignmentFlag.AlignCenter, self.text())
            if self.hasFocus():
                p.setPen(QPen(white(0.7), 1.2))
                p.drawRoundedRect(QRectF(self.rect()).adjusted(2, 2, -2, -2), 12, 12)

    def __init__(self, label, options, chosen, on_choose):
        super().__init__()
        self.setAccessibleName(label)
        self._place = None  # where the highlight is, counted in options
        self._motion = animate(self, self._move, 380, QEasingCurve.Type.OutQuint)
        line = QHBoxLayout(self)
        line.setContentsMargins(3, 3, 3, 3)
        line.setSpacing(2)
        self.buttons = []
        for index, (value, words) in enumerate(options):
            button = self.Option(words)
            button.setAccessibleDescription(label)
            button.setChecked(value == chosen)
            button.toggled.connect(lambda on, i=index, v=value: on and (glide(self._motion, float(self._place), float(i)), on_choose(v)))
            line.addWidget(button, round(QFontMetricsF(self.font()).horizontalAdvance(words)) + 12 if len(options) > 5 else 1)  # each the room its name needs, if there are many
            self.buttons.append(button)
        self._place = float(next((i for i, b in enumerate(self.buttons) if b.isChecked()), 0))

    def _move(self, value):
        self._place = value
        self.update()

    def paintEvent(self, event):
        p, area = painter_for(self), QRectF(self.rect())
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(well())
        p.drawRoundedRect(area, area.height() / 2, area.height() / 2)
        last = len(self.buttons) - 1
        first = max(0, min(last, int(self._place)))
        here, there, part = self.buttons[first].geometry(), self.buttons[min(last, first + 1)].geometry(), self._place - first
        chosen = QRectF(here.x() + (there.x() - here.x()) * part, 3, here.width() + (there.width() - here.width()) * part, area.height() - 6).adjusted(0.5, 0.5, -0.5, -0.5)
        p.setBrush(faded(accent(), 0.26))
        p.setPen(QPen(faded(accent(), 0.5), 1))
        p.drawRoundedRect(chosen, chosen.height() / 2, chosen.height() / 2)


class Switch(QAbstractButton):
    """Turns a setting on and off, or something else if the key is empty."""
    def __init__(self, key, label, then=lambda on: None):
        super().__init__()
        self.setText(label)
        self.setAccessibleName(label)
        self.setCheckable(True)
        self.setFixedSize(38, 22)
        self.setCursor(Qt.CursorShape.PointingHandCursor)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setChecked(bool(key) and settings.get(key))
        self._place = float(self.isChecked())
        self._motion = animate(self, self._move, 220)
        self.toggled.connect(lambda on: (glide(self._motion, self._place, float(on)), key and settings.put(key, on), then(on)))

    def _move(self, value):
        self._place = value
        self.update()

    def paintEvent(self, event):
        p, on, a = painter_for(self), self._place, accent()
        p.setPen(QPen(white(0.8), 1.2) if self.hasFocus() else Qt.PenStyle.NoPen)
        p.setBrush(white(0.16 * (1 - on)))
        area = QRectF(self.rect()).adjusted(1, 1, -1, -1)
        p.drawRoundedRect(area, 10, 10)
        p.setBrush(faded(a, 0.8 * on))
        p.drawRoundedRect(area, 10, 10)
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(QColor(240, 244, 248))
        p.drawEllipse(QRectF(3 + 16 * on, 3, 16, 16))


class Slider(QSlider):
    def __init__(self, label):
        super().__init__(Qt.Orientation.Horizontal)
        self.setAccessibleName(label)

    def wheelEvent(self, event):
        event.ignore()  # scrolling the panel must not change settings


class Spinner(QWidget):
    def __init__(self):
        super().__init__()
        self.setFixedSize(14, 14)
        self._angle = 0
        self._timer = QTimer(self, interval=40, timeout=self._turn)

    def showEvent(self, event):
        if not reduce_motion():
            self._timer.start()

    def hideEvent(self, event):
        self._timer.stop()

    def _turn(self):
        self._angle = (self._angle - 14) % 360
        self.update()

    def paintEvent(self, event):
        p = painter_for(self)
        p.setPen(QPen(accent(), 1.8, Qt.PenStyle.SolidLine, Qt.PenCapStyle.RoundCap))
        p.drawArc(QRectF(2, 2, 10, 10), self._angle * 16, 250 * 16)


class Drawer(QWidget):
    """Holds a panel that slides in from the side."""
    def __init__(self, panel, width, from_left, is_open):
        super().__init__()
        self.panel, self._full, self._from_left = panel, width, from_left
        panel.setParent(self)
        self._motion = animate(self, lambda value: self.setFixedWidth(round(value)), 420, QEasingCurve.Type.OutQuint)
        self._motion.finished.connect(lambda: panel.setVisible(self.width() > 0))  # nothing hidden may take the keyboard
        self.setFixedWidth(width if is_open else 0)
        panel.setVisible(is_open)

    def slide(self, is_open):
        if is_open:
            self.panel.show()
        glide(self._motion, float(self.width()), float(self._full if is_open else 0))

    def resizeEvent(self, event):
        self.panel.setGeometry(self.width() - self._full if self._from_left else 0, 0, self._full, self.height())


def draw_stage(p, area):
    """The dark pane that the orb and the map get in the light theme, because their light needs the dark."""
    if light:
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(QColor(8, 9, 13))
        p.drawRoundedRect(area, 24, 24)


class Backdrop(QWidget):
    """Black, with the orb's light in it. The light moves only when the assistant wakes or rests."""
    def __init__(self, state):
        super().__init__()
        self.state = state
        self._phase, self._awake = state.phase, 0.0
        self._color = self._from = self._to = phase_color(state.phase)
        self._tinting = animate(self, self._blend, 900)
        self._drifting = animate(self, self._drift, 2500, QEasingCurve.Type.InOutSine)
        state.changed.connect(self.refresh)

    def refresh(self):
        color = phase_color(self.state.phase)
        if color != self._to:
            self._from, self._to = QColor(self._color), color
            glide(self._tinting, 0.0, 1.0)
        if (self._phase == "idle") != (self.state.phase == "idle") and not reduce_motion():
            glide(self._drifting, self._awake, float(self.state.phase != "idle"))
        self._phase = self.state.phase

    def _blend(self, value):
        mix = lambda a, b: a + (b - a) * value
        self._color = QColor.fromRgbF(*(mix(a, b) for a, b in zip(self._from.getRgbF()[:3], self._to.getRgbF()[:3])))
        self.update()

    def _drift(self, value):
        self._awake = value
        self.update()

    def paintEvent(self, event):
        p, w, h, on = QPainter(self), self.width(), self.height(), self._awake
        p.fillRect(self.rect(), QColor(244, 246, 249) if light else QColor(4, 5, 7))
        for alpha, size, x, y in [(0.2, 0.75, 0.44 + 0.12 * on, 0.4), (0.1, 0.6, 0.24 - 0.16 * on, 0.86 + 0.14 * on),
                                  (0.08, 0.5, 0.98 - 0.18 * on, 0.16 - 0.14 * on)]:
            glow = QRadialGradient(QPointF(w * x, h * y), w * size / 2)
            glow.setColorAt(0, faded(self._color, alpha))
            glow.setColorAt(0.5, faded(self._color, alpha * 0.35))
            glow.setColorAt(1, faded(self._color, 0))
            p.fillRect(self.rect(), glow)


def text(words, style="", wrap=False):
    label = QLabel(words)
    label.setTextFormat(Qt.TextFormat.PlainText)
    dress(label, style)
    label.setWordWrap(wrap)
    label.setIndent(0)
    return label


class Elided(QLabel):
    """One line that ends in "…" when there is no room, with the rest in a tooltip."""
    def __init__(self, words="", style=""):
        super().__init__()
        self.setTextFormat(Qt.TextFormat.PlainText)
        dress(self, style)
        self.setText(words)

    def setText(self, words):
        super().setText(words)
        self.setToolTip(f"<p>{html.escape(words)}</p>" if words else "")

    def minimumSizeHint(self):
        return QSize(0, super().minimumSizeHint().height())

    def paintEvent(self, event):
        p = QPainter(self)
        words = self.fontMetrics().elidedText(self.text(), Qt.TextElideMode.ElideRight, self.width())
        self.style().drawItemText(p, self.rect(), Qt.AlignmentFlag.AlignVCenter, self.palette(), True, words, self.foregroundRole())


class Words(QTextEdit):
    """Text to read and copy, as tall as it needs. Unlike a label it can break a long path across lines."""
    def __init__(self, words="", tallest=16777215):
        super().__init__()
        self.tallest = tallest
        self.setReadOnly(True)
        self.setTabChangesFocus(True)
        self.setFrameShape(QFrame.Shape.NoFrame)
        self.setWordWrapMode(QTextOption.WrapMode.WrapAtWordBoundaryOrAnywhere)
        self.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        if tallest == 16777215:
            self.setVerticalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.viewport().setAutoFillBackground(False)
        self.document().setDocumentMargin(0)
        self.document().documentLayout().documentSizeChanged.connect(self._fit)
        self.setPlainText(words)

    def _fit(self, size):
        around = self.contentsMargins().top() + self.contentsMargins().bottom()
        self.setFixedHeight(min(self.tallest, max(18, math.ceil(size.height())) + around))

    def wheelEvent(self, event):
        super().wheelEvent(event) if self.tallest < 16777215 else event.ignore()


def scrolling(widget):
    area = QScrollArea()
    area.setWidgetResizable(True)
    area.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
    area.setWidget(widget)
    area.viewport().setAutoFillBackground(False)
    return area


def heading(words):
    return text(words, "font-size: 14px; font-weight: 600;")


def field(key, placeholder, label, then=lambda: None, width=None):
    line = QLineEdit(settings.get(key))
    line.setPlaceholderText(placeholder)
    line.setAccessibleName(label)
    if width:
        line.setFixedWidth(width)
        line.setAlignment(Qt.AlignmentFlag.AlignRight)
    line.textChanged.connect(lambda words: (settings.put(key, words), then()))
    return line


def row(words, *controls):
    line = QHBoxLayout()
    line.setSpacing(6)
    line.addWidget(words if isinstance(words, QLabel) else text(words))
    line.addStretch()
    for control in controls:
        line.addWidget(control)
    return line


def empty(layout):
    while item := layout.takeAt(0):
        if item.widget():
            item.widget().hide()
            item.widget().deleteLater()


def column(parent=None, spacing=11, margins=(0, 0, 0, 0)):
    layout = QVBoxLayout(parent) if parent else QVBoxLayout()
    layout.setSpacing(spacing)
    layout.setContentsMargins(*margins)
    return layout


def check():
    global light, _lit
    before = light, _lit
    try:
        light = _lit = False
        assert white(0.6) == QColor(255, 255, 255, 153) and readable(WARNING) == WARNING and "255,255,255,0.9" in sheet() and "ACCENT" not in themed("color: ACCENT", False)
        light = _lit = True
        assert white(1).red() < 20 and white(0.04).alpha() == 10 and white(0.5).alpha() > 153 and readable(WARNING).red() < 200 and readable(QColor(0, 0, 0)) == QColor(0, 0, 0)
        assert not re.search("255,255,255|color: white|#11161f|#ff7380", sheet() + themed(f"color: {WARNING.name()}", True)) and "255,255,255,0.9" in sheet(is_dark=True)
    finally:
        light, _lit = before

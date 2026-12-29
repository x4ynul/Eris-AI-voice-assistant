"""The box that Ctrl+K opens, over the rest of the window."""
from PySide6.QtCore import QEvent, QRectF, QSize, Qt
from PySide6.QtGui import QAccessible, QAccessibleAnnouncementEvent, QColor
from PySide6.QtWidgets import QLineEdit, QListWidget, QListWidgetItem, QStyle, QStyledItemDelegate, QWidget
import palette
from style import Glass, accent, column, dress, faded, painter_for, painting, raised, text, white

ROW, MOST = 32, 10


class _Row(QStyledItemDelegate):
    """The title, and what it is on the right."""
    def sizeHint(self, option, index):
        return QSize(100, ROW)

    def paint(self, p, option, index):
        painting(self.parent())
        p.save()
        p.setRenderHint(p.RenderHint.Antialiasing)
        area, font = QRectF(option.rect).adjusted(1, 1, -1, -1), option.font
        if option.state & QStyle.StateFlag.State_Selected:
            p.setPen(Qt.PenStyle.NoPen)
            p.setBrush(faded(accent(), 0.24))
            p.drawRoundedRect(area, 10, 10)
        area.adjust(10, 0, -10, 0)
        font.setPixelSize(11)
        p.setFont(font)
        p.setPen(white(0.6))
        place = index.data(Qt.ItemDataRole.UserRole).place
        p.drawText(area, Qt.AlignmentFlag.AlignVCenter | Qt.AlignmentFlag.AlignRight, place)
        area.setRight(area.right() - p.fontMetrics().horizontalAdvance(place) - 12)
        font.setPixelSize(13)
        p.setFont(font)
        p.setPen(white(0.92))
        p.drawText(area, Qt.AlignmentFlag.AlignVCenter, p.fontMetrics().elidedText(index.data(), Qt.TextElideMode.ElideRight, int(area.width())))
        p.restore()


class _Box(Glass):
    def paintEvent(self, event):
        p = painter_for(self)
        p.setPen(Qt.PenStyle.NoPen)
        p.setBrush(raised())
        p.drawRoundedRect(QRectF(self.rect()), self.radius, self.radius)
        p.end()
        super().paintEvent(event)


class PaletteView(QWidget):
    def __init__(self, window, items, choose):
        super().__init__(window)
        self._items, self._choose, self._before = items, choose, window.focusWidget()
        self.setAccessibleName("Find")
        self.box = _Box(20)
        self.box.setParent(self)
        lines = column(self.box, 8, (10, 10, 10, 10))
        self.ask = QLineEdit()
        self.ask.setObjectName("ask")
        self.ask.setPlaceholderText("Find a page, a setting, a skill or a conversation")
        self.ask.setAccessibleName("Find")
        self.ask.setAccessibleDescription("Arrow keys choose, Enter opens, Escape closes")
        self.ask.setFixedHeight(34)
        self.ask.textChanged.connect(self._refresh)
        self.ask.returnPressed.connect(self._open)
        self.ask.installEventFilter(self)
        self.list = QListWidget()
        dress(self.list, "QListWidget { background: transparent; border: none; outline: none; }")
        self.list.setItemDelegate(_Row(self.list))
        self.list.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        self.list.setFocusPolicy(Qt.FocusPolicy.NoFocus)  # the arrow keys work from the text box
        self.list.setAccessibleName("Found")
        self.list.itemClicked.connect(lambda item: self._open())
        self.nothing = text("Nothing found. This only searches; ask me anything in the box below.", "font-size: 12px; color: rgba(255,255,255,0.6); padding: 8px;", wrap=True)
        for part in (self.ask, self.list, self.nothing):
            lines.addWidget(part)
        self._refresh()
        self.resizeEvent(None)
        self.show()
        self.raise_()
        self.ask.setFocus()

    def _refresh(self):
        found = palette.find(self.ask.text(), self._items)
        self.list.clear()
        for item in found:
            line = QListWidgetItem(item.title, self.list)
            line.setData(Qt.ItemDataRole.UserRole, item)
            line.setData(Qt.ItemDataRole.AccessibleTextRole, f"{item.title}, {item.place}")
        self.list.setCurrentRow(0)
        self.list.setVisible(bool(found))
        self.nothing.setVisible(not found)
        self.list.setFixedHeight(min(MOST, len(found)) * ROW + 2)
        self.box.setFixedHeight(self.box.layout().sizeHint().height() if found else 100)

    def _open(self):
        if line := self.list.currentItem():
            item = line.data(Qt.ItemDataRole.UserRole)
            self.close_it()
            self._choose(item)

    def close_it(self, is_done=True):
        """is_done: False when something else ends it. What is typed next must not land in the text box, where Enter sends it."""
        if not is_done:
            self.window().setFocus()
        self.hide()
        self.parent().palette_view = None  # Qt deletes this one now
        self.deleteLater()
        if is_done and self._before:
            self._before.setFocus()

    def eventFilter(self, box, event):
        if event.type() == QEvent.Type.ShortcutOverride and event.key() == Qt.Key.Key_Escape:  # otherwise it would stop what Eris is doing
            event.accept()
            return True
        if event.type() != QEvent.Type.KeyPress:
            return False
        if event.key() == Qt.Key.Key_Escape:
            self.close_it()
        elif event.key() in (Qt.Key.Key_Down, Qt.Key.Key_Up):
            if count := self.list.count():
                self.list.setCurrentRow((self.list.currentRow() + (1 if event.key() == Qt.Key.Key_Down else -1)) % count)
                QAccessible.updateAccessibility(QAccessibleAnnouncementEvent(self.ask, self.list.currentItem().data(Qt.ItemDataRole.AccessibleTextRole)))  # the keyboard stays in the text box
        elif event.key() not in (Qt.Key.Key_Tab, Qt.Key.Key_Backtab):
            return False
        return True

    def mousePressEvent(self, event):
        if not self.box.geometry().contains(event.position().toPoint()):
            self.close_it()

    def resizeEvent(self, event):
        self.setGeometry(self.parent().rect())
        self.box.setFixedWidth(520)
        self.box.move((self.width() - 520) // 2, 92)

    def paintEvent(self, event):
        painter_for(self).fillRect(self.rect(), QColor(0, 0, 0, 115))

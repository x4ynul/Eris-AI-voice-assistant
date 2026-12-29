"""The memory in 3D: Eris in the middle, a hub for each kind around it, the notes around their hub, and what belongs to a project around that. The same as in Sources/BrainView.swift."""
import math, random, threading, time
from dataclasses import dataclass
import numpy as np
from PySide6.QtCore import QPointF, QRectF, Qt, QTimer
from PySide6.QtGui import QColor, QImage, QLinearGradient, QPainter, QPainterPath, QPen, QPixmap, QRadialGradient
from PySide6.QtWidgets import QWidget
import memory, settings
from orb import reduce_motion
from style import accent, draw_stage, faded, painter_for, white

TURN = 2.399963  # the golden angle, which spreads points evenly
COLORS = {"fact": QColor(77, 168, 255), "preference": QColor(255, 107, 158), "project": QColor(92, 242, 133), "how-to": QColor(255, 199, 92), "event": QColor(173, 133, 255)}


@dataclass
class Point:
    id: str
    note: object
    kind: str | None
    parent: int | None
    place: tuple
    size: float
    strength: float = 1
    grant: object = None

    @property
    def is_hub(self):
        return not self.note and not self.grant

    @property
    def title(self):
        if self.note:
            return "You" if self.note.id == "me" else self.note.name
        return self.grant.name if self.grant else memory.KINDS[self.kind] + "s" if self.kind else "Permissions"


# What the user allowed for longer hangs here as well. It is only shown: no note can become a permission.
PERMISSIONS = "\0permissions"
PERMISSION_COLOR = QColor(199, 235, 245)


def spot(grant):
    return f"\0permission {grant.kind} {grant.place}"


def edges(notes):
    owner = {word.lower(): note.id for note in notes for word in note.also}
    owner |= {note.id: note.id for note in notes}
    found = {}
    for note in notes:
        for link in [*note.links, note.project.lower()]:
            if (other := owner.get(link)) and other != note.id:
                found[tuple(sorted((note.id, other)))] = None
    return list(found)


def mixed(*parts):
    """The sum of vectors, each times a number."""
    return tuple(sum(v[i] * by for v, by in parts) for i in range(3))


def _cross(a, b):
    return (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])


def _unit(p):
    return mixed((p, 1 / max(1e-9, math.hypot(*p))))


def _sides(way):
    right = _unit(_cross(way, (0, 1, 0) if abs(way[1]) < 0.9 else (1, 0, 0)))
    return right, _cross(right, way)


class Map:
    def __init__(self, notes=(), strength=lambda note: 1, grants=()):
        self.points, self.edges, self.index = [], [], {}  # an edge: from, to, and whether it is a link or a branch
        links, degree = edges(notes), {}
        for edge in links:
            for id in edge:
                degree[id] = degree.get(id, 0) + 1
        size = lambda note: min(0.1, 0.045 + 0.011 * degree.get(note.id, 0))
        in_order = sorted(notes, key=lambda n: (n.created or 0, n.id))  # so that a new note doesn't move the older ones much
        projects = {}
        for note in in_order:
            if note.kind == "project":
                for name in (note.name, *note.also):
                    projects.setdefault(name.lower(), note)
        home = lambda note: None if note.kind == "project" else projects.get(note.project.lower())
        own = {kind: [n for n in in_order if n.kind == kind and not home(n)] for kind in memory.KINDS}
        self._add("", None, None, None, (0, 0, 0), 0.3)
        depth = min(1, max(map(len, own.values())) / 40)
        for i, (kind, those) in enumerate(own.items()):
            up, around = 0.8 - 0.4 * i, i * TURN
            way = (math.cos(around) * math.sqrt(1 - up * up), up, math.sin(around) * math.sqrt(1 - up * up))
            hub = self._add(f"\0{kind}", None, kind, 0, mixed((way, 1.05)), 0.12)
            (right, over), spread = _sides(way), min(1.05, 0.3 * math.sqrt(len(those)))
            for k, note in enumerate(those):
                tilt, at = 0.12 if len(those) == 1 else spread * math.sqrt((k + 0.5) / len(those)), k * TURN
                out = mixed((way, math.cos(tilt)), (right, math.cos(at) * math.sin(tilt)), (over, math.sin(at) * math.sin(tilt)))
                self._add(note.id, note, kind, hub, mixed((out, 1.85 + k * 7 % 5 * (0.1 + 0.08 * depth))), size(note), strength(note))
        count = {}
        for note in in_order:
            if not (project := home(note)):
                continue
            parent = self.index[project.id]
            k = count[project.id] = count.get(project.id, -1) + 1
            place = self.points[parent].place
            out = _unit(place)
            (right, over), far = _sides(out), 0.3 + 0.05 * math.sqrt(k)
            self._add(note.id, note, note.kind, parent, mixed((place, 1), (right, math.cos(k * TURN) * far), (over, math.sin(k * TURN) * far), (out, 0.16 + 0.03 * math.sqrt(k))), size(note) * 0.85, strength(note))
        for a, b in links:
            a, b = self.index[a], self.index[b]
            if self.points[a].parent != b and self.points[b].parent != a:
                self.edges.append((a, b, True))
        down = (0, -1, 0)
        hub, (right, over) = self._add(PERMISSIONS, None, None, 0, mixed((down, 1.05)), 0.12), _sides(down)
        for k, grant in enumerate(grants):
            tilt, at = min(1.05, 0.3 * math.sqrt(len(grants))) * math.sqrt((k + 0.5) / len(grants)), k * TURN
            out = mixed((down, math.cos(tilt)), (right, math.cos(at) * math.sin(tilt)), (over, math.sin(at) * math.sin(tilt)))
            self._add(spot(grant), None, None, hub, mixed((out, 1.6)), 0.055)
            self.points[-1].grant = grant

    def _add(self, id, note, kind, parent, *rest):
        self.index[id] = len(self.points)
        if parent is not None:
            self.edges.append((parent, len(self.points), False))
        self.points.append(Point(id, note, kind, parent, *rest))
        return len(self.points) - 1


class Camera:
    """From where the memory is seen. Everything glides to where it should be."""
    def __init__(self):
        self.yaw, self.pitch, self.distance, self.target, self.far = 0.5, -0.25, 8.5, (0, 0, 0), 5.6
        self._goal = [0.5, -0.25, 5.6, (0, 0, 0)]
        self._last, self._now, self.touched, self.places = None, 0, -100, {}

    def touch(self):
        self.touched = self._now

    def turn(self, x, y):
        self._goal[0] += x
        self._goal[1] = min(1.45, max(-1.45, self._goal[1] + y))
        self.touch()

    def zoom(self, by):
        self._goal[2] = min(10, max(1.1, self._goal[2] * by))
        self.touch()

    def fit(self, map):
        old, self.far = self.far, min(8, max(5, 3.3 * max(math.hypot(*p.place) for p in map.points)))
        if self._goal[2] == old:  # unless the user came closer
            self._goal[2] = self.far
        self.touch()

    def reset(self):
        self._goal[2:] = [self.far, (0, 0, 0)]
        self.touch()

    def look_at(self, place):
        """Flies to a point and turns it to the front."""
        yaw = math.atan2(place[0], -place[2]) + 0.35
        self._goal = [yaw + math.tau * round((self._goal[0] - yaw) / math.tau),  # the short way round
                      max(-1.2, min(1.2, -math.atan2(place[1], math.hypot(place[0], place[2])) * 0.7)), 2.7, mixed((place, 0.8))]
        self.touch()

    def step(self, now, map, is_still, is_free):
        past, self._last, self._now = min(0.1, max(0, now - (now if self._last is None else self._last))), now, now
        if is_free and not is_still and now - self.touched > 3:
            self._goal[0] += past * 0.07  # nobody holds it: it turns by itself
        near = 1 if is_still else 1 - math.exp(-past * 5)
        self.yaw += (self._goal[0] - self.yaw) * near
        self.pitch += (self._goal[1] - self.pitch) * near
        self.distance += (self._goal[2] - self.distance) * near
        self.target = mixed((self.target, 1 - near), (self._goal[3], near))
        new = {}
        for p in map.points:  # a new note grows out of its parent
            start = self.places.get(p.id) or (p.place if p.parent is None else new[map.points[p.parent].id])
            new[p.id] = mixed((start, 1 - near), (p.place, near))
        self.places = new

    def seen(self, p):
        """x and y from the middle, in units of the focal length, and the distance to the eye."""
        x, y, z = p[0] - self.target[0], p[1] - self.target[1], p[2] - self.target[2]
        c, s, cp, sp = math.cos(self.yaw), math.sin(self.yaw), math.cos(self.pitch), math.sin(self.pitch)
        x, z = x * c + z * s, z * c - x * s
        depth = z * cp + y * sp + self.distance
        return x / max(0.05, depth), -(y * cp - z * sp) / max(0.05, depth), depth


FRAMES = 72  # of a ball that turns once
SIGNS = "ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾅﾆﾇﾈﾊﾋﾎﾏﾐﾑﾒ0123456789"


def _cloud(x, y, z):
    """Soft noise from 0 to 1, as in the shader of the Mac."""
    corner = [np.floor(v) for v in (x, y, z)]
    fx, fy, fz = ((f := v - c) * f * (3 - 2 * f) for v, c in zip((x, y, z), corner))

    def chance(a, b, c):
        q = [((corner[i] + d) * 0.3183 + 0.1) % 1 * 17 for i, d in enumerate((a, b, c))]
        return q[0] * q[1] * q[2] * (q[0] + q[1] + q[2]) % 1
    mix = lambda a, b, t: a + (b - a) * t
    return mix(*(mix(*(mix(chance(0, b, c), chance(1, b, c), fx) for b in (0, 1)), fy) for c in (0, 1)), fz)


_balls = {}  # (frame, is_core): made once by a thread, because each takes longer than a picture may


def _make_balls():
    for frame in sorted(range(FRAMES), key=lambda i: i % 18):  # the first ones needed come first
        for is_core in (False, True):
            if (frame, is_core) not in _balls:
                _balls[frame, is_core] = _ball(frame, is_core)


def _ball(frame, is_core):
    """A ball of plasma with data on its surface: how much of the colour, and how much of the hot light. It reaches to 2.6 times its radius."""
    size = 224 if is_core else 128
    line = np.linspace(-2.6, 2.6, size, dtype=np.float32)
    whole = [np.zeros((size, size), np.float32) for _ in range(2)]
    wide = np.add.outer(line * line, line * line)
    near = np.abs(line) < 1.45  # there is nothing but a glow beyond
    x, y = np.meshgrid(line[near], line[near])
    d2 = x * x + y * y
    d, z = np.sqrt(d2), np.sqrt(np.maximum(0, 1.21 - d2))
    turned = frame / FRAMES * math.tau

    def surface(z):
        a, b = y * math.cos(1) - z * math.sin(1), y * math.sin(1) + z * math.cos(1)  # tilted, then turned
        u, w = x * math.cos(turned) - b * math.sin(turned), x * math.sin(turned) + b * math.cos(turned)
        inner = _cloud(u * 3.7, a * 3.7, w * 3.7)
        n = _cloud(*(v * 2.4 + 1 + 0.9 * inner for v in (u, a, w)))
        across, down = np.arctan2(w, u) * 3.5, a * 6.5
        h = np.sin(np.floor(across) * 12.99 + np.floor(down) * 78.2) * 43758.5 % 1
        off = np.hypot(across % 1 - 0.5, down % 1 - 0.5)
        return (1 - np.abs(2 * n - 1)) ** 6, (h > 0.5) * np.clip((0.34 - off) / 0.26, 0, 1) * (0.4 + 0.6 * np.sin(turned * (1 + np.floor(h * 4)) + h * 40) ** 2)
    front, back = surface(z), surface(-z)
    body = np.clip((1.12 + 0.5 * (_cloud(x * 2.2, y * 2.2, 0 * x + 1) - 0.5) - d) / 0.67, 0, 1)
    body = body * body * (3 - 2 * body)  # it has no edge: it thins out
    whole[0][np.ix_(near, near)] = body * (0.10 + 1.15 * front[0] + 0.45 * back[0])
    whole[1][np.ix_(near, near)] = body * (0.95 * front[1] + 0.35 * back[1] + (front[0] * 0.5 if is_core else 0))
    color = whole[0] + 0.34 * np.exp(-wide * 1.7) + 0.10 * np.exp(-np.sqrt(wide) * 1.8)
    hot = whole[1] + (0.35 * np.exp(-wide * 5) if is_core else 0.95 * np.exp(-wide * 11))
    return color, hot, np.clip((2.55 - np.sqrt(wide)) / 0.65, 0, 1)


class BrainView(QWidget):
    """Drag to turn it, use the wheel to come closer, click a note to fly there."""
    def __init__(self, on_choose, on_kind):
        super().__init__()
        self.setProperty("dark", True)  # what glows needs the dark, in the light theme too
        self.on_choose, self.on_kind, self.chosen, self.kind = on_choose, on_kind, None, None
        self.fitting = None  # the ids that a search or a kind leaves over, or None for all
        self.notes, self.map, self.camera, self.hovered = [], Map(), Camera(), None
        self._hits, self._press, self._moved, self._glows, self._balls, self._recent, self._signs = [], None, False, {}, {}, {}, {}
        self._sheets, self._columns = [], []  # of the matrix: what stands where, and how each column falls
        self._hit_nothing = self._is_waiting = False  # waiting: for a ball that isn't made yet
        self._cost, self._tint = 0, None  # of the last picture in milliseconds, and its colour
        self._timer = QTimer(self)
        self._timer.timeout.connect(self._tick)
        self.setMouseTracking(True)
        self.setMinimumHeight(160)
        self.setFocusPolicy(Qt.FocusPolicy.StrongFocus)
        self.setAccessibleName("Memory in 3D. Use Page Up and Page Down to move between notes, the arrow keys to turn it, plus and minus to come closer.")

    # What it shows

    def show_notes(self, notes, grants=()):
        self.notes, self.map = notes, Map(notes, memory.strength, grants)
        self.camera.fit(self.map)
        self.update()

    def choose(self, id):
        was, self.chosen = self.chosen, id
        self.on_choose(next((n for n in self.notes if n.id == id), None))
        if was != id:  # otherwise the user keeps the view they turned to
            self._look()

    def _look(self):
        if self.chosen in self.map.index:
            self.camera.look_at(self.map.points[self.map.index[self.chosen]].place)
        else:
            self.camera.reset()
        self.update()

    # Time. Nothing runs while nobody sees it.

    def _is_still(self):
        return reduce_motion()

    def showEvent(self, event):
        if len(_balls) < FRAMES * 2 and not any(t.name == "balls" for t in threading.enumerate()):
            threading.Thread(target=_make_balls, name="balls", daemon=True).start()
        self.camera._now = time.monotonic()  # it glides in from now on
        self.camera.touch()
        self._timer.start(33)

    def hideEvent(self, event):
        self._timer.stop()

    def _tick(self):
        window = self.window()
        if window.isMinimized() or window.windowHandle() and not window.windowHandle().isExposed():
            return
        is_busy = time.monotonic() - self.camera.touched < 1.5
        self._timer.setInterval(round(max(16, self._cost * 1.3) if is_busy else max(66 if settings.get("mode") == "eco" else 33, self._cost * 4)))  # many notes: fewer pictures, so that the rest stays quick
        if is_busy or self._is_waiting or not self._is_still():
            self.update()

    # The mouse, the wheel and the keys

    def _under(self, at):
        """The nearest to the eye, or else what is just beside the pointer."""
        near = [(math.hypot(x - at.x(), y - at.y()), size, depth, id) for id, x, y, size, depth in self._hits]
        inside = [(depth, id) for gap, size, depth, id in near if gap <= size]
        beside = [(gap - size, id) for gap, size, depth, id in near if gap < max(13, size + 5)]
        return min(inside or beside)[1] if beside else None

    def _click(self, id):
        kind = id[1:] if id and id[0] == "\0" and id[1:] in memory.KINDS else None
        if not id:
            self.on_kind(None)
            self.choose(None)
            self.camera.reset()
        elif kind:
            self.choose(None)
            self.on_kind(None if self.kind == kind else kind)
        else:
            self.choose(None if id == self.chosen else id)

    def mousePressEvent(self, event):
        self._press, self._moved = event.position(), False

    def mouseMoveEvent(self, event):
        at = event.position()
        if self._press is None:
            hovered = self._under(at)
            if hovered != self.hovered:
                self.hovered = hovered
                self.update()
            return self.setCursor(Qt.CursorShape.OpenHandCursor if hovered is None else Qt.CursorShape.PointingHandCursor)
        way = at - self._press
        if not self._moved and math.hypot(way.x(), way.y()) < 4:  # a click that shakes
            return
        self._press, self._moved = at, True
        self.setCursor(Qt.CursorShape.ClosedHandCursor)
        self.camera.turn(-way.x() * 0.007, way.y() * 0.007)
        self.update()

    def mouseReleaseEvent(self, event):
        id = self._under(event.position())
        if self._press is not None:
            self._hit_nothing = id is None
        if self._press is not None and not self._moved and id is not None:
            self._click(id)
        self._press = None

    def mouseDoubleClickEvent(self, event):
        if self._hit_nothing:  # after a click on a note it has already moved away
            self._click(None)  # twice on nothing: back to the start

    def leaveEvent(self, event):
        self.hovered = None

    def wheelEvent(self, event):
        self.camera.zoom(math.exp(-event.angleDelta().y() / 120 * 0.16))
        self.update()
        event.accept()

    def keyPressEvent(self, event):
        key, K = event.key(), Qt.Key
        if way := {K.Key_Left: (-0.25, 0), K.Key_Right: (0.25, 0), K.Key_Up: (0, -0.2), K.Key_Down: (0, 0.2)}.get(key):
            self.camera.turn(*way)
        elif by := {K.Key_Plus: 0.8, K.Key_Equal: 0.8, K.Key_Minus: 1.25}.get(key):
            self.camera.zoom(by)
        elif key in (K.Key_PageUp, K.Key_PageDown) and self.notes:
            ids, step = [note.id for note in self.notes], 1 if key == K.Key_PageDown else -1
            self.choose(ids[(ids.index(self.chosen) + step) % len(ids)] if self.chosen in ids else ids[0])
        elif key == K.Key_Escape and (self.chosen or self.kind):
            self._click(None)
        else:
            return super().keyPressEvent(event)
        self.update()

    # The picture

    def _glow(self, p, x, y, radius, color, light):
        """A soft light. It is drawn once for each colour and then only stretched, which is much faster."""
        if light <= 0.004 or radius < 0.5:
            return
        picture = self._glows.get(color.rgb())
        if not picture:
            picture = self._glows[color.rgb()] = QPixmap(128, 128)
            picture.fill(Qt.GlobalColor.transparent)
            shade = QRadialGradient(64, 64, 64)
            for at, strength in ((0, 1), (0.3, 0.35), (1, 0)):
                shade.setColorAt(at, faded(color, strength))
            q = QPainter(picture)
            q.fillRect(0, 0, 128, 128, shade)
            q.end()
        p.setOpacity(min(1, light))
        p.drawPixmap(QRectF(x - radius, y - radius, radius * 2, radius * 2), picture, QRectF(0, 0, 128, 128))
        p.setOpacity(1)

    def paintEvent(self, event):
        start, now, still = time.perf_counter(), time.monotonic(), self._is_still()
        self.camera.step(now, self.map, still, self.chosen is None and self.hovered is None and self._press is None)
        p = painter_for(self)
        p.setRenderHint(QPainter.RenderHint.SmoothPixmapTransform)
        draw_stage(p, QRectF(self.rect()))
        self.draw(p, 0 if still else now % 3600)
        p.end()
        self._cost = (time.perf_counter() - start) * 1000

    def draw(self, p, now):
        self._now, self._frame, self._budget, self._is_waiting = now, int(now * 5), 0.006, False
        p.setCompositionMode(QPainter.CompositionMode.CompositionMode_Plus)
        width, height, points, camera, color = self.width(), self.height(), self.map.points, self.camera, accent()
        if color.rgb() != self._tint:
            self._tint, self._glows, self._balls, self._recent, self._signs = color.rgb(), {}, {}, {}, {}
        self._crowd = min(1, math.sqrt(150 / len(points)))  # so that many lights don't burn out to white
        focus, chosen = min(width, height * 1.25) * 1.12, self.map.index.get(self.chosen)
        self._matrix(p, now, color)
        lit = {b if a == chosen else a for a, b, _ in self.map.edges if chosen is not None and chosen in (a, b)}
        spots = []  # x, y, depth, size, light, colour
        for i, point in enumerate(points):
            x, y, depth = camera.seen(camera.places.get(point.id, point.place))
            light = min(1, max(0.12, 1.25 - (depth - camera.distance + 2) * 0.22)) * min(1, max(0, (depth - 0.25) * 2.5)) * (0.65 + 0.35 * point.strength)  # far ones are dim, and those at the eye are gone
            if point.note:
                if self.fitting is not None:
                    light *= 1.15 if point.id in self.fitting else 0.13
                elif chosen is not None and i != chosen and i not in lit:
                    light *= 0.35
            elif point.grant:
                light *= 0.13 if self.fitting is not None else 0.35 if chosen is not None and i != chosen and i not in lit else 1
            elif i and self.kind and point.kind != self.kind:
                light *= 0.25
            spots.append((width / 2 + x * focus, height / 2 + y * focus, depth, point.size * focus / max(0.3, depth), 1.3 if i == chosen else light, COLORS.get(point.kind) or (PERMISSION_COLOR if i else color)))
        self._rays(p, now, spots[0])
        for n, (a, b, is_link) in enumerate(self.map.edges):
            self._line(p, now, n, a, spots[a], spots[b], is_link, chosen is not None and chosen in (a, b))
        for i in sorted(range(len(spots)), key=lambda i: -spots[i][2]):
            if spots[i][4] > 0.01:
                self._core(p, now, spots[0], focus) if i == 0 else self._node(p, points[i], spots[i], i == chosen)
        p.setCompositionMode(QPainter.CompositionMode.CompositionMode_SourceOver)
        self._names(p, spots, lit, chosen)
        self._hits = [(point.id, *spot[:2], spot[3], spot[2]) for point, spot in zip(points, spots) if spot[4] > 0.05]

    def _line(self, p, now, n, start, a, b, is_link, is_lit):
        light = min(a[4], b[4]) * (0.95 if is_lit else 0.6 if start == 0 else 0.5 if is_link else 0.3) * (1 if is_lit or start == 0 else self._crowd)
        if light < 0.015:
            return
        one, two = QPointF(a[0], a[1]), QPointF(b[0], b[1])
        if self._crowd < 1 and start and not is_lit:  # drawing one plainly is several times faster
            p.setPen(QPen(faded(b[5], light * 0.5), 0.8))
            return p.drawLine(one, two)
        thick, long = 1.6 if start == 0 else 1.5 if is_lit else 0.8, max(1, math.hypot(b[0] - a[0], b[1] - a[1]))
        bow = 0 if start == 0 else (n * 13 % 9 - 4) * 0.028  # like a nerve, not like a ruler
        side = QPointF(-(b[1] - a[1]), b[0] - a[0])
        path = QPainterPath(one)
        path.quadTo((one + two) / 2 + side * bow * 2, two)
        for by, strength in ((4, 0.16), (1, 0.7)) if start == 0 or is_lit else ((1, 0.6),):
            shade = QLinearGradient(one, two)
            shade.setColorAt(0, faded(a[5], min(1, light * strength)))
            shade.setColorAt(1, faded(b[5], min(1, light * strength)))
            p.strokePath(path, QPen(shade, thick * by))
        # Bits that stream along it, and a thought that travels.
        for i in range(max(1, min(8, int(long / 60)))):
            at = (now * 16 / long + (i + n * 0.61 % 1) / max(1, min(8, int(long / 60)))) % 1
            spot = one + (two - one) * at + side * bow * (1 - (2 * at - 1) ** 2)
            self._glow(p, spot.x(), spot.y(), thick * 1.8 + 1, b[5], min(1, light * 1.5) * math.sin(at * math.pi))
        way = (now * (0.16 + n * 7 % 10 * 0.018) + n * 0.618) % 1
        near, far = max(0.05, a[2]), max(0.05, b[2])
        depth = 1 / ((1 - way) / near + way / far)
        along = way * depth / far  # even in space, not on the screen
        spot = one + (two - one) * along + side * bow * (1 - (2 * along - 1) ** 2)
        self._glow(p, spot.x(), spot.y(), (24 if start == 0 else 15) / max(1, depth) + 1.5, white(1), min(1, light * 1.7) * math.sin(way * math.pi))

    def _plasma(self, p, x, y, r, color, light, frame, is_core=False):
        offset = (frame - self._frame) % FRAMES  # one of the four that are made first, so it stands in for a frame that isn't there yet
        key, own = (color.rgb(), frame % FRAMES if (frame % FRAMES, is_core) in _balls else offset, is_core), (color.rgb(), offset, is_core)
        if key not in self._balls and own not in self._recent and key[1:] not in _balls:  # not made yet
            self._is_waiting = True
            return self._glow(p, x, y, r * 2, color, light)
        if key not in self._balls and key[1:] in _balls and (self._budget > 0 or own not in self._recent):  # otherwise the one before will do until there is time
            start = time.perf_counter()
            if len(self._balls) > FRAMES * 9:
                self._balls.clear()
            amount, hot, fade = _balls[key[1:]]
            tint = np.array([color.blueF(), color.greenF(), color.redF()], np.float32)
            rgb = (1 - np.exp(-1.75 * (amount[..., None] * tint + hot[..., None] * (tint * 0.35 + 0.65)))) * fade[..., None]
            data = (np.concatenate([rgb, rgb.max(-1, keepdims=True)], -1) * 255).astype(np.uint8)
            size = len(data)
            self._balls[key] = QPixmap.fromImage(QImage(data.tobytes(), size, size, size * 4, QImage.Format.Format_ARGB32_Premultiplied).copy())
            self._budget -= time.perf_counter() - start
        picture = self._recent[own] = self._balls.get(key) or self._recent[own]
        p.setOpacity(max(0, min(1, light)))
        p.drawPixmap(QRectF(x - r * 2.6, y - r * 2.6, r * 5.2, r * 5.2), picture, QRectF(picture.rect()))
        p.setOpacity(1)

    def _node(self, p, point, spot, is_chosen):
        x, y, _, size, light, color = spot
        r, frame = max(2, size) * (1.22 if self.hovered == point.id else 1), self._frame + self.map.index[point.id] % 4 * 18
        self._plasma(p, x, y, r, color, light * (1 if is_chosen or point.is_hub else 0.4 + 0.6 * self._crowd), frame)
        if is_chosen:  # a hub and the chosen note wear a sight that turns
            p.setPen(QPen(faded(color.lighter(150), 0.8), 1.3))
            for i in range(3):
                p.drawArc(QRectF(x - r * 1.62, y - r * 1.62, r * 3.24, r * 3.24), round((i * 120 - self._now * 21) * 16), 78 * 16)
        elif point.is_hub:
            pen = QPen(faded(color, min(1, light * 0.55)), 1)
            pen.setDashPattern([1, 5])
            pen.setDashOffset(self._now * 2)
            p.setPen(pen)
            p.setBrush(Qt.BrushStyle.NoBrush)
            p.drawEllipse(QPointF(x, y), r * 1.45, r * 1.45)

    def _core(self, p, now, spot, focus):
        """Eris itself: a small sun with rings that tumble around it."""
        x, y, _, r, light, color = spot
        r, light, bright = r * (1 + 0.03 * math.sin(now * 1.3)), min(1, max(0.25, light)), color.lighter(130)
        self._glow(p, x, y, r * 4.2, color, 0.4 * light)
        for i in range(3):
            tilt, lean, far, last = 0.5 + i * 1.05 + now * (-0.13 if i == 1 else 0.13), i * 2.1 + now * 0.09, 0.43 + 0.075 * i, None
            for step in range(73):  # light runs around each ring
                a = step / 72 * math.tau
                u, v, w = math.cos(a), math.sin(a) * math.cos(tilt), math.sin(a) * math.sin(tilt)
                at = self.camera.seen(((u * math.cos(lean) + w * math.sin(lean)) * far, v * far, (w * math.cos(lean) - u * math.sin(lean)) * far))
                at, run = QPointF(self.width() / 2 + at[0] * focus, self.height() / 2 + at[1] * focus), (0.5 + 0.5 * math.cos(a - now * (0.9 + 0.3 * i) * (-1 if i == 1 else 1))) ** 5
                if last and (i != 1 or step % 3):
                    p.setPen(QPen(faded(bright, (0.1 + 0.75 * run) * light), 0.9 + 0.9 * run))
                    p.drawLine(last, at)
                last = at
        self._plasma(p, x, y, r, color, light, self._frame, True)
        if r > 15:
            font = self.font()
            font.setPixelSize(int(min(20, r * 0.34)))
            font.setWeight(font.Weight.Black)
            p.setCompositionMode(QPainter.CompositionMode.CompositionMode_SourceOver)
            p.setFont(font)
            for dx, dy, shade in [(math.cos(i) * far, math.sin(i) * far, QColor(0, 18, 33, round(45 * light))) for far in (1.5, 3) for i in range(7)] + [(0, 0, white(0.4 + 0.6 * light))]:  # a dark shadow, as it is in the brightest place
                p.setPen(shade)
                p.drawText(QRectF(x - 100 + dx, y - 20 + dy, 200, 40), Qt.AlignmentFlag.AlignCenter, settings.name().upper()[:12])
            p.setCompositionMode(QPainter.CompositionMode.CompositionMode_Plus)

    def _rays(self, p, now, spot):
        """Light that streams out of the middle."""
        x, y, _, size, light, color = spot
        for i in range(44):
            a, wave = i * TURN + now * 0.012, 0.5 + 0.5 * math.sin(now * (0.25 + i % 7 * 0.06) + i * 1.7)
            long = size * (3 + 6.5 * (i * 13 % 17) / 17) * (0.8 + 0.2 * wave)
            end = QPointF(x + math.cos(a) * long, y + math.sin(a) * long)
            shade = QLinearGradient(QPointF(x, y), end)
            shade.setColorAt(0, faded(color, 0.16 * wave * min(1, light)))
            shade.setColorAt(1, faded(color, 0))
            p.setPen(QPen(shade, 2 if i % 5 == 0 else 0.8))
            p.drawLine(QPointF(x, y), end)

    def _sign(self, number, high, color):
        key = number, high
        if key not in self._signs:
            sharp = self.devicePixelRatioF()
            picture = self._signs[key] = QPixmap(round(high * 1.4 * sharp), round(high * 1.4 * sharp))
            picture.setDevicePixelRatio(sharp)
            picture.fill(Qt.GlobalColor.transparent)
            q = QPainter(picture)
            font = q.font()
            font.setFamilies(["MS Gothic", "Yu Gothic", "Hiragino Sans"])
            font.setPixelSize(high)
            q.setFont(font)
            q.setPen(color)
            q.translate(high * 1.4, 0)
            q.scale(-1, 1)  # mirrored
            q.drawText(QRectF(0, 0, high * 1.4, high * 1.4), Qt.AlignmentFlag.AlignCenter, SIGNS[number])
            q.end()
        return self._signs[key]

    def _matrix(self, p, now, color):
        """Signs that fall, very faint, and lights that now and then shoot through and light up the signs near them."""
        width, height, luck, lights = self.width(), self.height(), random.Random(), []
        for i in range(7):
            every = 5 + 1.7 * i
            turn = now / every + 0.37 * i
            luck.seed(int(turn) * 7 + i)
            way, is_level, lane, is_back = turn % 1 * every / (1.1 + 1.6 * luck.random()), luck.random() < 0.65, luck.random(), luck.random() < 0.5
            if way < 1 and luck.random() > 0.25:  # otherwise nothing this time
                whole = width if is_level else height
                head = way * (whole + 420)
                lights.append((is_level, int(lane * (height if is_level else width) / 22) * 22, whole - head if is_back and is_level else head, 1 if is_back and is_level else -1, min(1, way * 10, (1 - way) * 5)))
        soft = lambda x, y: min(1, max(0, min(x, width - x) / 32)) * min(1, max(0, min(y, height - y) / 32))  # it fades out at the edges
        for layer, (wide, high, size) in enumerate(((11, 14, 9), (17, 22, 14))):
            across, down = width // wide + 8, height // high + 6
            if len(self._sheets) <= layer or self._sheets[layer].shape != (across, down):
                luck.seed(layer)
                del self._sheets[layer:], self._columns[layer:]
                self._sheets.append(np.random.default_rng(layer).integers(0, len(SIGNS), (across, down)))
                self._columns.append([(luck.random() > 0.35, 26 + 30 * luck.random(), 0.035 + 0.06 * luck.random(), luck.random()) for _ in range(across)])
            sheet, dim = self._sheets[layer], 0.75 if layer == 0 else 1
            for _ in range(3):  # each changes in its own time
                sheet[random.randrange(across), random.randrange(down)] = random.randrange(len(SIGNS))
            left, top = -((self.camera.yaw * 26 * (layer + 1)) % wide) - wide, (self.camera.pitch * 18 * (layer + 1)) % high - high
            moved = int(self.camera.yaw * 26 * (layer + 1) // wide)
            for i in range(across):
                own = (i + moved) % across
                is_there, rows, speed, start = self._columns[layer][own]
                x = left + i * wide
                if not is_there or x > width:
                    continue
                calm = 0.3 + 0.7 * min(1, max(0, (abs(x / width - 0.5) - 0.05) / 0.35))  # quiet behind the memory
                head = (now * speed + start) % 1 * rows
                for repeat in range(int(down / rows) + 2):
                    for k in range(11):
                        j = int(head + (repeat - 1) * rows) + 1 - k
                        if 0 <= j < down:
                            p.setOpacity((0.34 if k == 0 else 0.17 * (1 - k / rows) ** 5 + 0.02) * dim * calm * soft(x + wide / 2, top + (j + 0.5) * high))
                            p.drawPixmap(QPointF(x, top + j * high), self._sign(int(sheet[own, j]), size, color))
            for is_level, lane, head, back, fade in lights:
                for along in range(0, 230, wide if is_level else high):
                    for off in range(-36, 37, high if is_level else wide):
                        x, y = (head + back * along, lane + off) if is_level else (lane + off, head - along)
                        i, j = int((x - left) // wide), int((y - top) // high)
                        if 0 <= i < across and 0 <= j < down:
                            p.setOpacity(min(1, 0.6 * dim * fade * math.exp(-along / 95 - abs(off) / 26) * soft(x, y)))
                            p.drawPixmap(QPointF(left + i * wide, top + j * high), self._sign(int(sheet[(i + moved) % across, j]), size, color))
        p.setOpacity(1)
        for is_level, lane, head, back, fade in lights:
            fade *= soft(width / 2, lane) if is_level else soft(lane, height / 2)
            one, two = (QPointF(head, lane), QPointF(head + back * 330, lane)) if is_level else (QPointF(lane, head), QPointF(lane, head - 330))
            for thick, strength in ((7, 0.06), (1.4, 0.6)):
                shade = QLinearGradient(one, two)
                for at, tint, light in ((0, color.lighter(130), 1), (0.1, color, 0.7), (0.2, color, 0.5), (0.35, color, 0.3), (0.6, color, 0.12), (1, color, 0)):
                    spot = one + (two - one) * at
                    shade.setColorAt(at, faded(tint, strength * fade * light * soft(spot.x(), spot.y())))
                p.setPen(QPen(shade, thick))
                p.drawLine(one, two)
            self._glow(p, one.x(), one.y(), 9, white(1), 0.8 * fade * soft(one.x(), one.y()))

    def _names(self, p, spots, lit, chosen):
        """The names that fit without covering each other: the chosen note first, then what it is linked to, the hubs, and the nearest."""
        points, core, font = self.map.points, spots[0], self.font()
        taken, shown = [QRectF(core[0] - core[3] * 0.8, core[1] - core[3] * 0.5, core[3] * 1.6, core[3])], 0
        order = lambda i: -3 if i == chosen else -2.5 if points[i].id == self.hovered else -2 if i in lit else -1 if points[i].is_hub else spots[i][2]
        for i in sorted(range(1, len(points)), key=order):
            point, (x, y, depth, size, light, _), is_top = points[i], spots[i], order(i) < -1.5
            if shown == 40 or not is_top and light < 0.3:
                continue
            note, name, is_hub = point.note, point.title, point.is_hub
            name = ("\U0001f512\ufe0e " if note and note.is_private else "") + (name[:23] + "…" if len(name) > 24 else name)
            font.setPixelSize(int(min(13, max(10, 27 / max(0.3, depth) + 4))) if not is_hub else 13)
            font.setWeight(font.Weight.DemiBold if is_hub or is_top else font.Weight.Normal)
            p.setFont(font)
            wide, high = p.fontMetrics().horizontalAdvance(name) + 6, p.fontMetrics().height()
            at = QRectF(x - wide / 2, y + size + 4, wide, high)
            if i != chosen and any(at.adjusted(-3, -1, 3, 1).intersects(other) for other in taken):
                continue
            taken.append(at)
            shown += 1
            p.setPen(white(min(1, light * (0.95 if is_hub else 0.85) + 0.1)))
            p.drawText(at, Qt.AlignmentFlag.AlignCenter, name)


def check():
    """Everything has a place of its own, and the camera sees what it flies to."""
    notes = [memory.Note(f"N{i}", facts=f"[[N{(i * 7 + 1) % 60}]]", created=i, kind=list(memory.KINDS)[i % 5], project="N2" if i % 6 == 0 else "") for i in range(60)]
    map, camera = Map(notes), Camera()
    assert len(map.points) == len(map.index) == 67 and len(Map().points) == 7
    from permissions import Grant
    allowed = Map(notes, grants=[Grant("site", f"{i}.com") for i in range(9)])
    assert len(allowed.points) == 76 and all(p.parent == allowed.index[PERMISSIONS] and not p.note for p in allowed.points if p.grant)
    parent = lambda id: map.points[map.points[map.index[id]].parent].id
    assert parent("n6") == "n2" and parent("n7") == "\0project", (parent("n6"), parent("n7"))
    assert min(math.dist(a.place, b.place) for i, a in enumerate(map.points) for b in map.points[:i]) > 0.07
    for point in map.points[1:]:
        camera.look_at(point.place)
        camera.step(1, map, True, False)
        x, y, depth = camera.seen(point.place)
        assert abs(x) < 0.35 and abs(y) < 0.35 and 0.8 < depth < camera.distance, (point.id, x, y, depth)

"""Finds the text of an error in the window in front, and where it stands. The same as in Sources/Fault.swift."""
import time, zlib
from dataclasses import dataclass, field
import reading
from reading import Refusal

_CLOSED = {50000, 50003, 50006, 50009, 50010, 50011, 50014, 50027, 50037}  # buttons, choices, pictures, menus, scroll bars, thumbs and title bars
GONE = "The window has changed since, so I can't show you the place any more. Ask me about the error again."


@dataclass
class Spot:
    """Where an error was seen. It keeps no text, only a sign of it, and not beyond the next request."""
    sign: int | None  # None if the text was read from a picture
    box: tuple  # left, top, right and bottom, in real pixels
    window: int
    frame: tuple  # of the window
    at: float = field(default_factory=time.monotonic)


def visible(box, frame):
    left, top, right, bottom = max(box[0], frame[0]), max(box[1], frame[1]), min(box[2], frame[2]), min(box[3], frame[3])
    return (left, top, right, bottom) if right - left >= 3 and bottom - top >= 3 else None


def on_screen(part, frame):
    """From parts of a picture (left, top, width, height) to the screen."""
    x, y, w, h = part
    width, height = frame[2] - frame[0], frame[3] - frame[1]
    return round(frame[0] + x * width), round(frame[1] + y * height), round(frame[0] + (x + w) * width), round(frame[1] + (y + h) * height)


def _pieces(screen, root, is_dialog):
    import selected
    for element, kind, _ in screen.walk(root, lambda kind: kind in _CLOSED):
        is_long = kind in (selected.EDIT, selected.DOCUMENT) or screen.class_name(element) == "TermControl"
        try:
            text = screen.visible(element) if is_long else screen.name(element) if kind == selected.TEXT else ""
        except OSError:
            text = ""
        if text.strip():
            yield text, is_dialog, element, is_long


def in_elements(window, app):
    """(its text, the app, Spot), or None if no element tells of one. Not on the main thread. Raises OSError."""
    import selected, win
    with selected.Automation() as screen:
        root = screen.element(window)
        if not root:
            return None
        pieces = list(_pieces(screen, root, screen.class_name(root) == "#32770"))  # a dialog of Windows
        found = reading.fault([piece[:2] for piece in pieces])
        if not found:
            return None
        text, at, line = found
        words, _, element, is_long = pieces[at]
        words = words.splitlines()[line].strip()
        try:
            box = is_long and screen.box_of_line(element, words) or screen.box(element)
        except OSError:
            box = screen.box(element)
        return text, app, Spot(zlib.crc32(words.encode("utf-8", "replace")), box, window, win.bounds_of(window))


def in_picture(lines, app, window, frame):
    """The same from what was read in a picture of the window: (text, its place as parts of the picture)."""
    words = [text for text, _ in lines]
    best = reading.pick(words)
    return best and (reading.around(words, best[1]), app, Spot(None, on_screen(lines[best[1]][1], frame), window, frame))


def now(spot):
    """Where it is now. Not on the main thread."""
    import look, win
    try:
        window, _, app = look.front()
    except Refusal:
        raise Refusal(GONE) from None
    if window != spot.window:
        raise Refusal(GONE)
    frame, box = win.bounds_of(window), spot.box
    if spot.sign is None:
        if (frame[2] - frame[0], frame[3] - frame[1]) != (spot.frame[2] - spot.frame[0], spot.frame[3] - spot.frame[1]):
            raise Refusal(GONE)
        x, y = frame[0] - spot.frame[0], frame[1] - spot.frame[1]
        box = box[0] + x, box[1] + y, box[2] + x, box[3] + y
    else:
        again = in_elements(window, app)  # found again, and it has to be the same
        if not again or again[2].sign != spot.sign:
            raise Refusal(GONE)
        box = again[2].box
    if not (seen := visible(box, frame)):
        raise Refusal("It's outside the part of the window that you can see. Scroll to it and ask me again.")
    return seen


def check():
    assert visible((10, 10, 50, 30), (0, 0, 40, 40)) == (10, 10, 40, 30) and visible((10, 50, 50, 70), (0, 0, 40, 40)) is None
    assert on_screen((0.5, 0.25, 0.1, 0.5), (100, 200, 300, 400)) == (200, 250, 220, 350)
    lines = [("Shop", (0, 0, 0.1, 0.1)), ("Connection failed", (0.5, 0.25, 0.1, 0.5)), ("Try later", (0, 0, 0, 0))]
    text, app, spot = in_picture(lines, "Shop", 7, (100, 200, 300, 400))
    assert (text, app, spot.box, spot.sign, spot.window) == ("Shop\nConnection failed\nTry later", "Shop", (200, 250, 220, 350), None, 7) and in_picture(lines[:1], "", 7, (0, 0, 9, 9)) is None

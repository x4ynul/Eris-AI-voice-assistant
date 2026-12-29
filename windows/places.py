"""Where windows are, and putting them back there. Their titles are never kept: those tell what someone works on.
The same as in Sources/Places.swift; both have to pass "places" in tests/chronos.json.

A box is [left, top, width, height] in real pixels. A place is {"box", "screen", "max"}: the screen it was on, and whether it filled that.
A screen is (all of it, the part without the taskbar), the main one first."""
import json, math, sys, threading, time
import log

MOST = 6  # windows of one app


# Working it out

def fit(box, screen, screens):
    """Where the window goes now. Screens may be gone or smaller, and wherever it ends up, its top has to be in reach. None if that can't be said."""
    if not screens or box[2] < 1 or box[3] < 1:
        return None
    same = next((one for one in screens if one[0] == screen), None)
    if same and is_reachable(box, screens):
        return box
    full, area = same or next((one for one in screens if one[0][2:] == screen[2:]), screens[0])
    is_same_size = full[2:] == screen[2:]

    def line(i):
        """One direction: as far from the edge as before, or in proportion on a screen of another size."""
        at, size, start, room = box[i], box[i + 2], area[i], area[i + 2]
        new = min(size, room)
        free = room - new
        share = min(1, max(0, (at - screen[i]) / (screen[i + 2] - size))) if screen[i + 2] > size else 0
        return min(start + free, max(start, full[i] + at - screen[i] if is_same_size else math.floor(start + share * free + 0.5))), new
    (x, w), (y, h) = line(0), line(1)
    return [x, y, w, h]


def is_reachable(box, screens):
    """Enough of its top edge can be seen to drag it."""
    x, y, w, _ = box
    return any(ay - 8 <= y <= ay + ah - 30 and min(x + w, ax + aw) - max(x, ax) >= min(100, w) for _, (ax, ay, aw, ah) in screens)


def is_full_screen(box, screens):
    return any(box[0] <= x and box[1] <= y and box[0] + box[2] >= x + w and box[1] + box[3] >= y + h for (x, y, w, h), _ in screens)


def match(boxes, windows):
    """Which window goes where: one that is there already stays, the others go by their order from front to back. Pairs of (box, window)."""
    pairs, left = {}, list(range(len(windows)))
    for i, box in enumerate(boxes):
        if (there := next((k for k in left if windows[k] == box), None)) is not None:
            pairs[i] = there
            left.remove(there)
    for i in range(len(boxes)):
        if i not in pairs and left:
            pairs[i] = left.pop(0)
    return sorted(pairs.items())


def _overlap(a, b):
    return max(0, min(a[0] + a[2], b[0] + b[2]) - max(a[0], b[0])) * max(0, min(a[1] + a[3], b[1] + b[3]) - max(a[1], b[1]))


def place_of(box, is_max, screens):
    """None for one that fills the screen like a film: it has no place."""
    if not screens or not is_max and is_full_screen(box, screens):
        return None
    screen = max((full for full, _ in screens), key=lambda full: _overlap(full, box))
    return {"box": box, "screen": screen, **({"max": True} if is_max else {})}


def is_place(place):
    is_box = lambda box: isinstance(box, list) and len(box) == 4 and all(isinstance(n, (int, float)) and abs(n) < 1e6 for n in box)  # also no NaN
    return isinstance(place, dict) and is_box(place.get("box")) and is_box(place.get("screen"))


# Putting back

_turn = 0


def begin():
    """What is still waited for doesn't matter any more."""
    global _turn
    _turn += 1


def put(wanted, new, app_of):
    """{the app's id: its places}, those of them that are only starting, and what tells the app of a window. A new app takes a while until its
    windows are there: a few tries, and then it is left as it is."""
    mine = _turn
    left, done = {id: [place for place in places if is_place(place)] for id, places in wanted.items()}, set()

    def work():
        import win
        for i, wait in enumerate((0.3, 0.7, 1, 2, 3, 5)):
            waiting = {id for id, places in left.items() if places and (i < 2 or id in new)}
            if not waiting:
                return
            time.sleep(wait)
            if mine != _turn:
                return
            screens, there = win.screens(), {}
            for window, _, title, *_ in win.windows():
                if window not in done and win.is_ordinary(window) and (id := app_of(win.program_of(window), title)) in waiting:
                    there.setdefault(id, []).append((window, *win.box_of(window)))
            for id, windows in there.items():
                windows = [(window, box, is_max) for window, box, is_max in windows if is_max or not is_full_screen(box, screens)]
                boxes = [fit(place["box"], place["screen"], screens) for place in left[id]]
                pairs = match(boxes, [box for _, box, _ in windows])
                for i_place, k in pairs:
                    window, box, is_max = windows[k]
                    done.add(window)
                    if boxes[i_place] and (box, is_max) != (boxes[i_place], bool(left[id][i_place].get("max"))):
                        win.move(window, boxes[i_place], bool(left[id][i_place].get("max")))
                left[id] = [place for n, place in enumerate(left[id]) if n not in dict(pairs)]

    def run():
        try:
            work()
        except (OSError, ValueError) as problem:  # they stay where they are
            log.add("windows were not put back", problem)
    threading.Thread(target=run, daemon=True).start()


def check_shared(file):
    """No window is moved."""
    cases = json.loads(file.read_text("utf-8"))["places"]
    for one in cases["fit"]:
        now = fit(one["box"], one["screen"], one["screens"])
        assert now == one["to"] and (now is None or is_reachable(now, one["screens"])), (one["what"], now)
    for one in cases["match"]:
        assert [list(pair) for pair in match(one["boxes"], one["windows"])] == one["pairs"], one["what"]
    print("places passed")


def check():
    from types import SimpleNamespace
    from unittest import mock
    screens = [([0, 0, 1920, 1080], [0, 0, 1920, 1032])]
    assert place_of([0, 0, 1920, 1080], False, screens) is None and place_of([-8, -8, 1936, 1048], True, screens)["max"] and place_of([10, 10, 500, 400], False, screens) == {"box": [10, 10, 500, 400], "screen": [0, 0, 1920, 1080]}
    assert not is_place({"box": [0, 0, 1], "screen": [0, 0, 1, 1]}) and not is_place({"box": [0, 0, 1, float("nan")], "screen": [0, 0, 1, 1]}) and not is_place([])
    # A new app whose window comes at the third try, one that runs already, a dialog, and a film that fills the screen.
    tries, moved = [], []
    boxes = {1: ([5, 5, 300, 300], False), 2: ([0, 0, 1920, 1080], False), 3: ([9, 9, 300, 300], False), 4: ([7, 7, 300, 300], False)}

    def windows():
        tries.append(1)
        return [(window, 0, "secret", 1, 1) for window in ((1, 2, 4) if len(tries) < 3 else (1, 2, 3, 4))]
    fake = SimpleNamespace(screens=lambda: screens, windows=windows, is_ordinary=lambda window: window != 4, program_of=lambda window: "new" if window == 3 else "old", box_of=boxes.get, move=lambda *given: moved.append(given))
    place = {"box": [100, 100, 500, 400], "screen": [0, 0, 1920, 1080]}
    with mock.patch.dict(sys.modules, win=fake), mock.patch(f"{__name__}.time", SimpleNamespace(sleep=lambda _: None)), mock.patch(f"{__name__}.threading", SimpleNamespace(Thread=lambda target, daemon: SimpleNamespace(start=target))):
        put({"old": [place, place], "new": [{**place, "max": True}], "gone": [place]}, {"new", "gone"}, lambda program, title: program)
        assert moved == [(1, [100, 100, 500, 400], False), (3, [100, 100, 500, 400], True)] and len(tries) == 6, (moved, tries)

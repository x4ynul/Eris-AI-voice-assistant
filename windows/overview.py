"""What is at work, what waits, what is allowed and what Eris uses. Only measured while somebody sees it. The words are the same as in Sources/Overview.swift."""
import json, math, os, sys, tempfile, threading, time
from datetime import datetime
from pathlib import Path
from PySide6.QtCore import QEvent, QTimer, Signal
from PySide6.QtWidgets import QFrame, QHBoxLayout, QWidget
import settings
from style import Button, Elided, column, empty, text, white

SMALL = "font-size: 11px; color: rgba(255,255,255,0.6);"


def size(count):
    mega = max(0, count) / 1e6
    return "less than 1 MB" if mega < 1 else f"{math.floor(mega + 0.5)} MB" if mega < 1000 else f"{mega / 1000:.1f} GB"


def share(part):
    return "less than 1%" if part < 0.01 else f"{math.floor(min(part, 1) * 100 + 0.5)}%"


def words(use, stored, has_voice):
    """use is the memory in bytes and the share of the whole processor, stored what is the user's and what is the voice's."""
    voice = "The voice is loaded." if has_voice else "The voice isn't loaded. It comes when you talk to me."
    if not use:
        return [voice]
    processor = "" if use[1] is None else f" and {share(use[1])} of the processor"
    return [f"I use {size(use[0])} of memory{processor}, with the helpers I started.", voice] + (
        [f"Stored: {size(stored[0])} of notes, conversations and lists, and {size(stored[1])} for the voice."] if stored else [])


def family(first, processes):
    """Eris and everything it started, such as the AI and the voice. processes are pairs of a process and its parent."""
    found = [first]
    for one in found:
        found += [child for child, parent in processes if parent == one and child not in found]
    return found


def look():
    """The memory of all of them, and the seconds of the processor since each began. None if Windows doesn't tell."""
    if sys.platform != "win32":
        return None
    import ctypes
    from ctypes import wintypes

    class Entry(ctypes.Structure):
        _fields_ = [("size", wintypes.DWORD), ("usage", wintypes.DWORD), ("id", wintypes.DWORD), ("heap", ctypes.c_size_t), ("module", wintypes.DWORD), ("threads", wintypes.DWORD),
                    ("parent", wintypes.DWORD), ("priority", wintypes.LONG), ("flags", wintypes.DWORD), ("name", wintypes.WCHAR * 260)]

    class Counters(ctypes.Structure):
        _fields_ = [("size", wintypes.DWORD), ("faults", wintypes.DWORD)] + [(name, ctypes.c_size_t) for name in ("peak_set", "set", "peak_paged", "paged", "peak_pool", "pool", "file", "peak_file", "private")]
    system = ctypes.WinDLL("kernel32", use_last_error=True)
    system.CreateToolhelp32Snapshot.argtypes, system.CreateToolhelp32Snapshot.restype = [wintypes.DWORD, wintypes.DWORD], wintypes.HANDLE
    system.OpenProcess.argtypes, system.OpenProcess.restype = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD], wintypes.HANDLE
    system.CloseHandle.argtypes = [wintypes.HANDLE]
    system.Process32FirstW.argtypes = system.Process32NextW.argtypes = [wintypes.HANDLE, ctypes.POINTER(Entry)]
    system.GetProcessTimes.argtypes = [wintypes.HANDLE] + [ctypes.POINTER(ctypes.c_uint64)] * 4
    system.K32GetProcessMemoryInfo.argtypes = [wintypes.HANDLE, ctypes.POINTER(Counters), wintypes.DWORD]
    all_of_them = system.CreateToolhelp32Snapshot(2, 0)  # TH32CS_SNAPPROCESS
    if all_of_them in (None, ctypes.c_void_p(-1).value):
        return None
    pairs, one = [], Entry(size=ctypes.sizeof(Entry))
    try:
        is_there = system.Process32FirstW(all_of_them, ctypes.byref(one))
        while is_there:
            pairs.append((one.id, one.parent))
            is_there = system.Process32NextW(all_of_them, ctypes.byref(one))
    finally:
        system.CloseHandle(all_of_them)
    memory, seconds, mine = 0, {}, None
    for id in family(os.getpid(), pairs):
        if not (process := system.OpenProcess(0x1000, False, id)):  # PROCESS_QUERY_LIMITED_INFORMATION
            continue
        try:
            began, ended, kernel, user = (ctypes.c_uint64() for _ in range(4))
            counters = Counters(size=ctypes.sizeof(Counters))
            if not system.GetProcessTimes(process, *map(ctypes.byref, (began, ended, kernel, user))) or not system.K32GetProcessMemoryInfo(process, ctypes.byref(counters), counters.size):
                continue
            mine = began.value if mine is None else mine
            if began.value < mine:  # older than Eris: Windows gives the number of a parent that is gone to somebody else
                continue
            memory += counters.private
            seconds[id] = (kernel.value + user.value) / 1e7
        finally:
            system.CloseHandle(process)
    return (memory, seconds) if seconds else None


def part_of(old, new, span, cores):
    """Of the whole processor. One that has only just begun or ended counts from the next look on."""
    if span <= 0 or cores <= 0:
        return 0
    return min(1, sum(max(0, seconds - old[id]) for id, seconds in new.items() if id in old) / span / cores)


def stored(folder):
    mine = voice = 0
    for place, folders, names in os.walk(folder):
        inside = os.path.relpath(place, folder).replace("\\", "/").split("/")[0] == "voice"
        for name in names:
            try:
                count = os.lstat(os.path.join(place, name)).st_size
            except OSError:
                continue
            mine, voice = (mine, voice + count) if inside else (mine + count, voice)
    return mine, voice


def last(group, acts):
    """The last thing that was done for a request. Excluded apps are not named here."""
    return next((act.what for act in reversed(acts) if act.group == group and "excluded apps" not in act.what), None)


class OverviewCard(QFrame):
    """At the top of the activity."""
    EVERY = 3000
    _came = Signal(object)  # measuring takes a moment, beside the window

    def __init__(self, app, show):
        super().__init__()
        from window import GrantList  # it needs this file, too
        self.app, self._show, self._seen, self._window = app, show, None, None
        self.use = self.sizes = self._before = None
        self._turn = 0
        self.setObjectName("card")
        self.setStyleSheet("#card { background: rgba(255,255,255,0.04); border-radius: 16px; }")
        lines = column(self, 14, (13, 13, 13, 13))
        self.work, self.waits, self.grants = column(spacing=7), QWidget(), GrantList(app)
        self.waiting = column(self.waits, 7)
        self.grants.setObjectName("plain")
        self.grants.setStyleSheet("#plain { background: transparent; border: none; }")
        self.grants.column.setContentsMargins(0, 0, 0, 0)
        self.uses = text("", SMALL, wrap=True)
        lines.addLayout(self.work)
        lines.addWidget(self.waits)
        lines.addWidget(self.grants)
        below = column(spacing=7)
        below.addWidget(text("What I use", "font-size: 12.5px;"))
        below.addWidget(self.uses)
        lines.addLayout(below)
        self._timer = QTimer(self, interval=self.EVERY, timeout=self._measure)
        self._came.connect(self._take)
        app.state.changed.connect(self._refresh)

    @property
    def is_measuring(self):
        return self._timer.isActive()

    def showEvent(self, event):
        super().showEvent(event)
        if self._window is not self.window():
            self._window = self.window()
            self._window.installEventFilter(self)
        self._refresh()
        self._follow()

    def hideEvent(self, event):
        super().hideEvent(event)
        self._stop()

    def eventFilter(self, window, event):
        if event.type() in (QEvent.Type.WindowStateChange, QEvent.Type.Hide, QEvent.Type.Show):
            QTimer.singleShot(0, self, self._follow)
        return False

    def _follow(self):
        """A window that is closed or minimised shows nothing."""
        if not self.isVisible() or self.window().isMinimized():
            return self._stop()
        if self.is_measuring:
            return
        self._timer.start()
        self._measure()
        turn, folder = self._turn, settings.folder
        threading.Thread(target=lambda: self._send(turn, sizes=stored(folder)), daemon=True).start()  # once is enough

    def _stop(self):
        self._timer.stop()
        self._before, self._turn = None, self._turn + 1

    def _measure(self):
        turn = self._turn
        threading.Thread(target=lambda: self._send(turn, use=look(), at=time.monotonic()), daemon=True).start()

    def _send(self, turn, **found):
        try:
            self._came.emit((turn, found))
        except RuntimeError:  # the window is gone
            pass

    def _take(self, news):
        turn, found = news
        if turn != self._turn:
            return
        if "sizes" in found:
            self.sizes = found["sizes"]
        elif found["use"]:
            (memory, seconds), at = found["use"], found["at"]
            now = part_of(self._before[1], seconds, at - self._before[0], os.cpu_count() or 1) if self._before else self.use and self.use[1]
            self.use, self._before = (memory, now), (at, seconds)
        self._tell()

    def _tell(self):
        said = "\n".join(words(self.use, self.sizes, self.app.speaker.is_loaded))
        if said != self.uses.text():
            self.uses.setText(said)

    def _refresh(self):
        if not self.isVisible():
            return
        state = self.app.state
        unapproved = [one.skill.name for one in state.skills if not one.is_approved]
        seen = [(job, last(job.group, state.acts)) for job in state.tasks], len(self.app.brain.approvals), len(state.held), unapproved, state.phase == "asking"
        self._tell()
        if seen == self._seen:
            return
        self._seen = seen
        empty(self.work)
        self.work.addWidget(text("At work now", "font-size: 12.5px;"))
        if not state.tasks:
            self.work.addWidget(text("Nothing.", SMALL))
        for job, deed in seen[0]:
            buttons = [Button(f"Show what was done for {job.prompt[:60]}", lambda job=job: self._show(job), "Show", hint="Goes to what it has done so far")] if any(act.group == job.group for act in state.acts) else []
            began = datetime.fromtimestamp(time.time() - (time.monotonic() - job.started))
            self.work.addWidget(self._row(job.prompt, f"Since {began:%H:%M}" + (f" · {deed}" if deed else ""), *buttons,
                                          Button(f"Stop {job.prompt[:60]}", lambda job=job: self.app.brain.cancel(job), "Stop", color=lambda: white(0.8))))
        empty(self.waiting)
        questions, held = seen[1:3]
        self.waits.setVisible(bool(questions or held or unapproved))
        self.waiting.addWidget(text("Waits for you", "font-size: 12.5px;"))
        if questions:
            buttons = [] if state.phase == "asking" else [Button("Open the question", self.app.open_window, "Open")]
            self.waiting.addWidget(self._row("A question that needs your OK" if questions == 1 else f"{questions} questions that need your OK", "", *buttons))
        if held:
            bell = Button("Things that wait", None, "1 thing waits" if held == 1 else f"{held} things wait", hint="What I wanted to tell you, but not aloud now")
            bell.clicked.connect(lambda: self.window()._show_held(bell))
            self.waiting.addWidget(self._row("Something I wanted to tell you", "", bell))
        if unapproved:
            self.waiting.addWidget(self._row(f"The skill “{unapproved[0]}” needs your approval" if len(unapproved) == 1 else f"{len(unapproved)} skills need your approval", "",
                                             Button("Open the skills", lambda: self.app._set("shows_skills", True), "Open")))

    @staticmethod
    def _row(title, more, *buttons):
        line = QWidget()
        across, told = QHBoxLayout(line), column(spacing=2)
        across.setContentsMargins(0, 0, 0, 0)
        across.setSpacing(8)
        name = Elided(" ".join(title.split()), "font-size: 12px; color: rgba(255,255,255,0.85);")
        told.addWidget(name)
        if more:
            told.addWidget(Elided(more, SMALL))
        across.addLayout(told, 1)
        for one in buttons:
            across.addWidget(one)
        return line


def check():
    assert words(None, None, True) == ["The voice is loaded."] and len(words((5e8, 0.02), (2e6, 1e9), False)) == 3 and "processor" not in words((5e8, None), None, True)[0]
    assert part_of({1: 1, 2: 5}, {1: 2, 3: 9}, 2, 5) == 0.1 and part_of({}, {1: 2}, 0, 8) == 0
    assert family(1, [(2, 1), (3, 2), (4, 9), (1, 3)]) == [1, 2, 3]
    if sys.platform == "win32":
        memory, seconds = look()
        assert memory > 1e6 and os.getpid() in seconds

    class Act:
        def __init__(self, what):
            self.what, self.group = what, "a"
    acts = [Act("Read a file"), Act("Held back: Signal is on your list of excluded apps")]
    assert last("a", acts) == "Read a file" and last("b", acts) is None
    with tempfile.TemporaryDirectory() as place:
        (Path(place) / "voice" / "deep").mkdir(parents=True)
        (Path(place) / "a.db").write_bytes(bytes(50_000))
        (Path(place) / "voice" / "deep" / "b").write_bytes(bytes(200_000))
        assert stored(place) == (50_000, 200_000)


def check_shared(file):
    cases = json.loads(Path(file).read_text(encoding="utf-8"))["overview"]
    for count, expected in cases["sizes"]:
        assert size(float(count)) == expected, (count, size(float(count)))
    for part, expected in cases["shares"]:
        assert share(float(part)) == expected, (part, share(float(part)))

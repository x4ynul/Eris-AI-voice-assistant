"""Starts approved skills at their time, or when a file lands or an app opens. The same as in Sources/Triggers.swift.

The app calls tick() every second. That only compares numbers, unless something is due."""
import os, re, sys, time
from datetime import datetime, timedelta
import activity, forge, guard, privacy, quick, settings, skill, summary, worker

_MOST_AN_HOUR = 20
_HALF = (".crdownload", ".download", ".part", ".partial", ".tmp", ".opdownload")  # half of a download isn't a file yet


class Triggers:
    def __init__(self, later):
        self._later = later
        self.start = lambda kept, values, reason: None  # or why not
        self.missed = lambda text: None  # also what is due
        self._reminds = False
        self.is_running = lambda id: False
        self.on_folders = lambda folders: None  # which ones to watch; the app then calls look()
        self._next = None  # when the next one is due
        self._known, self._sizes = {}, {}  # folder: names, and sizes while they settle
        self._settling = {}  # folder: the look that counts
        self._landed, self._lately = {}, {}  # id: files it has yet to see, and when events started it
        self._programs, self._looked = None, 0

    def refresh(self):
        """After a skill has changed, or a private session has ended."""
        self.plan()
        kept = [] if privacy.is_on else [one.skill.event for one in forge.everything() if one.is_ready and one.skill.event]
        wanted = {folder for folder in (skill.where(event.place) for event in kept if event.kind == "file") if _may_watch(folder) and os.path.isdir(folder)}
        self._known = {folder: self._known[folder] if folder in self._known else _files(folder) for folder in wanted}
        self.on_folders(sorted(wanted))
        if not any(event.kind != "file" for event in kept):
            self._programs = None

    def resume(self):
        """What landed before a restart and is still there. Call it once, after the work that was going on has been taken up."""
        for id, file in forge.landed():
            if os.path.exists(file):
                self._landed.setdefault(id, []).append(file)
        for id in list(self._landed):
            self.feed(id)

    def _keep(self):
        return forge.keep_landed([(id, file) for id, files in self._landed.items() for file in files])

    def tick(self, now=None):
        now = now or datetime.now()
        if self._next and now >= self._next or self._reminds != settings.get("remindDeadlines"):
            self.plan(now)
        if self._programs is not None or any(one.is_ready and one.skill.event and one.skill.event.kind != "file" for one in forge.everything()):
            if not privacy.is_on and time.monotonic() - self._looked >= 3:
                self._looked = time.monotonic()
                self.seen(skill.running())

    # Time

    def plan(self, now=None):
        """Runs what is due, and notes when the next one is."""
        now, self._next, soonest = now or datetime.now(), None, None
        self._reminds = settings.get("remindDeadlines")
        if privacy.is_on:
            return  # it starts nothing that would leave traces
        for one in forge.everything():
            if not one.is_ready or not (schedule := one.skill.schedule):
                continue
            last = min(datetime.fromtimestamp(one.fired), now)
            if (at := due(schedule, last, now)) and forge.fired(one.id, now.timestamp()):
                last = now
                if self.is_running(one.id):  # it may wait for an answer: no second question on top of the first
                    activity.add(f"Skill: {one.skill.name}", "Left out", "It was still at work from the time before", is_held=True)
                elif now - at <= timedelta(hours=1):
                    self._start(one, {}, schedule.words)
                else:
                    activity.add(f"Skill: {one.skill.name}", "Missed", f"I wasn't running at {at:%H:%M on %A}", is_held=True)
                    if schedule.date:
                        self.missed(f"I missed “{one.skill.name}” at {at:%H:%M on %A}, because I wasn't running.")
            if soon := schedule.next(now, last):
                soonest = min(soonest or soon, soon)
        news, soon = summary.remind(now)
        if news:
            self.missed(news)
        self._next = min(filter(None, (soonest, soon)), default=None)

    def _start(self, one, values, words):
        if problem := self.start(one, values, skill.capital(words)):
            self.missed(f"“{one.skill.name}” didn't start: {problem}")

    # Events

    def seen(self, programs):
        """What runs now. The first look only learns it."""
        before, self._programs = self._programs, programs
        if before is None:
            return
        for kind, changed in (("opens", programs - before), ("quits", before - programs)):
            if changed:
                self.happened(kind, lambda event: quick.programs(event.place) & changed and not (kind == "quits" and quick.programs(event.place) & programs))

    def happened(self, kind, fits, files=()):
        if privacy.is_on:
            return
        for one in forge.everything():
            event = one.skill.event
            if not one.is_ready or not event or event.kind != kind or not fits(event):
                continue
            mine = [file for file in files if not event.ending or file.lower().endswith("." + event.ending)]
            if kind == "file" and not mine:
                continue
            # One that sets itself off again must end some time.
            count = len(self._recent(one.id, [time.monotonic()]))
            if count > _MOST_AN_HOUR:
                if count == _MOST_AN_HOUR + 1:
                    self.missed(f"“{one.skill.name}” has started {_MOST_AN_HOUR} times within an hour, so I'm pausing it for a while.")
                if mine:
                    self._landed.setdefault(one.id, []).extend(mine)
                    self._keep()
                self._later(3601, lambda id=one.id: self.feed(id))
            elif kind == "file":
                self._landed.setdefault(one.id, []).extend(mine)
                self._keep()
                self.feed(one.id)
            elif not self.is_running(one.id):
                self._start(one, {}, event.words)

    def _recent(self, id, more=()):
        self._lately[id] = [at for at in self._lately.get(id, []) if time.monotonic() - at < 3600] + list(more)
        return self._lately[id]

    def feed(self, id):
        """Gives a skill the files that landed: all at once if it can take several, or else one after the other."""
        files = self._landed.get(id)
        if not files or self.is_running(id) or privacy.is_on:
            return
        one = forge.by_id(id)
        if not one or not one.is_ready or not one.skill.event:
            del self._landed[id]
            self._keep()
            return
        if len(self._recent(id)) > _MOST_AN_HOUR:
            return
        names = re.findall(r"\{\{\s*(files?)\s*\}\}", one.skill.body)
        now = files[:1] if "file" in names and "files" not in names else files
        self._landed[id] = files[len(now):]
        if not self._keep():  # or it could get them twice
            return
        self._start(one, {"file": now[0], "files": "\n".join(now)}, one.skill.event.words)

    def ended(self, id, was_stopped):
        """A run is over. If the user stopped it, they don't want the rest either."""
        if was_stopped and self._landed.pop(id, None):
            self._keep()
        self._later(0, lambda: self.feed(id))

    def look(self, folder, sizes=None):
        """Something changed in a folder. Waits until the new files have stopped growing."""
        mine = self._settling[folder] = object()

        def settled():
            if self._settling.get(folder) is not mine or folder not in self._known:
                return
            now = _files(folder)
            new = sorted(now - self._known[folder])
            if not new:
                self._known[folder] = now
                return
            found = {name: _size(os.path.join(folder, name)) for name in new}
            if found != sizes:
                return self.look(folder, found)
            self._known[folder] = now
            self.happened("file", lambda event: skill.where(event.place) == folder, [os.path.join(folder, name) for name in new])
        self._later(2, settled)


def _may_watch(folder):
    return sys.platform != "win32" or guard.is_ordinary(folder)


def _files(folder):
    return {name for name in worker.files_in(folder) if not name.lower().endswith(_HALF)}


def _size(path):
    try:
        with open(path, "rb"):  # whoever still writes it often keeps it locked
            return os.path.getsize(path)
    except IsADirectoryError:
        return 0
    except OSError:
        return 0 if os.path.isdir(path) else object()  # not ready: never equal to the last look


def due(schedule, last, now):
    """The latest time that has come since last. Those before it are over: nothing is made up for twice."""
    if schedule.every:
        return now if now - last >= timedelta(minutes=schedule.every) else None
    found, at = None, max(last, now - timedelta(days=8))
    while (one := schedule.next(at, last)) and one <= now:
        found = at = one
    return found


def check():
    """Once for each time, a file each, and nothing on top of a run that still waits."""
    import tempfile
    from pathlib import Path
    from unittest import mock
    import settings
    from skill import Event, Schedule, Skill, Step
    at = lambda day, hour, minute=0: datetime(2027, 3, day, hour, minute)
    work, once, often = Schedule("08:00", [1, 2, 3, 4, 5]), Schedule("10:30", date="2027-03-03"), Schedule(every=30)
    assert due(work, at(1, 7), at(1, 8)) == at(1, 8) and due(work, at(1, 8), at(1, 9)) is None and due(work, at(1, 7), at(4, 9)) == at(4, 8)  # once, not four times
    assert due(once, at(1, 0), at(9, 0)) == at(3, 10, 30) and due(often, at(1, 8), at(1, 8, 29)) is None and due(often, at(1, 8), at(1, 12))
    with tempfile.TemporaryDirectory() as place, mock.patch.object(settings, "folder", Path(place)), mock.patch.object(forge, "on_change", lambda: None), mock.patch.object(activity, "is_checking", True), \
            mock.patch(f"{__name__}._may_watch", lambda folder: True):  # Windows keeps temporary folders in AppData, which isn't watched
        try:
            waiting, started, busy = [], [], set()
            one = Triggers(lambda seconds, action: waiting.append(action))
            one.start = lambda kept, values, reason: started.append(values.get("file", reason)) or busy.add(kept.id)
            one.is_running = busy.__contains__

            def go_on():
                for action in [waiting.pop(0) for _ in waiting[:]]:
                    action()
            folder = Path(place) / "in"
            folder.mkdir()
            (folder / "old.txt").write_text("a")
            forge.save(Skill("File it", [Step("say", "{{file}}")], event=Event("file", str(folder), "txt")), "you", True)
            one.refresh()
            for name in ("a.txt", "b.txt", "c.md", "d.txt.part", ".e.txt"):
                (folder / name).write_text("a")
            one.look(skill.where(str(folder)))
            go_on()
            assert not started  # it could still be growing
            go_on()
            assert [os.path.basename(file) for file in started] == ["a.txt"]
            assert [os.path.basename(file) for _, file in forge.landed()] == ["b.txt"]  # it waits, also through a restart
            two, again = Triggers(one._later), []
            two.start = lambda kept, values, reason: again.append(values["file"])
            two.resume()
            assert [os.path.basename(file) for file in again] == ["b.txt"] and not forge.landed()
            busy.clear()
            one.ended("file-it", False)
            go_on()
            assert [os.path.basename(file) for file in started] == ["a.txt", "b.txt"]
            forge.delete("file-it")
            started.clear()
            busy.clear()
            forge.save(Skill("Player", [Step("say", "a")], event=Event("opens", "Spotify")), "you", True)
            for programs in ({"a"}, {"a", "spotify"}, {"a", "spotify"}, {"a"}):
                one.seen(programs)
            assert started == ["When Spotify opens"]
            forge.delete("player")
            forge.save(Skill("Often", [Step("say", "a")], schedule=Schedule(every=5)), "you", True)
            started.clear()
            now = datetime.now()
            one.plan(now + timedelta(seconds=301))
            one.plan(now + timedelta(seconds=602))  # still at work
            assert started == ["Every 5 minutes"]
        finally:
            activity.end_private()
            forge.close()

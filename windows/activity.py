"""What the assistant did, kept on this PC so the user can look it up later, and what to paste into a bug report."""
import base64, hashlib, json, os, platform, re, time, uuid
from dataclasses import asdict, dataclass, field, replace
from pathlib import Path
import files, log, memory, privacy, settings

LIMIT = 300


@dataclass
class Act:
    heard: str  # the request behind it
    what: str
    detail: str = ""
    is_held: bool = False  # it was stopped, or waited for the user
    level: int | None = None  # not known for what the app does by itself
    is_private: bool = False  # from a private session, so it is never saved
    time: float = field(default_factory=time.time)
    id: str = field(default_factory=lambda: uuid.uuid4().hex)
    group: str | None = None  # the request or the skill run it belongs to. Older ones have none
    look: str | None = None  # of the file, as this left it
    was: str | None = None  # the same, before this. "none" if there was no file


def _file():
    return settings.folder / "activity.json"


def _load():
    try:
        saved = [Act(**act) for act in json.loads(_file().read_text("utf-8"))]
        saved = [act for act in saved if isinstance(act.time, (int, float)) and all(isinstance(text, str) for text in (act.heard, act.what, act.detail, act.id, act.group or "", act.look or "", act.was or "")) and act.level in (None, *range(5))]
        return [replace(act, heard=privacy.hide(act.heard), detail=privacy.hide(act.detail)) for act in saved]  # older versions hid nothing
    except FileNotFoundError:
        return []
    except (OSError, ValueError, TypeError):
        try:
            os.replace(_file(), _file().with_suffix(".damaged"))  # keep it, because the next action replaces the file
        except OSError:
            pass
        return []


acts = _load()
on_change = on_take_back = lambda: None
is_checking = False  # then nothing is written down


class Undo:
    """The way files were before the assistant changed them: their paths, and what they held (None if they did not exist).
    Up to 1.2.4 notes were files, too, and only those have a `now`. `notes` is what memory.changes() returns, `items` are decisions and bookmarks. `moved` is (from, to, whether it is a copy)."""
    def __init__(self, old, now=None, notes=None, items=None, is_secret=False, moved=None, use="", selection=None):
        self.old, self.now, self.notes, self.items, self.moved = old, now, notes, items, moved
        self.selection = selection  # selected.Change: the text the user had selected
        self.use = use  # of the tool, so that its end can be told
        self.is_secret = is_secret  # a secret one is never written down, and only works until the app quits

    CHANGED = "Couldn't undo it, because it has changed since"

    @property
    def path(self):
        """The file that this is about."""
        return next(iter(self.old), None) or self.moved and self.moved[1]

    def run(self, is_mine=lambda path: True):
        """Why it could not be done, or None. is_mine knows whether a file still looks the way Eris left it: newer work of the user stays."""
        if self.notes:
            return memory.take_back(self.notes)
        if self.selection:
            return self.selection.take_back()
        if self.items:  # decisions and bookmarks
            import kept
            return kept.take_back(self.items)
        if self.now is not None:
            return "Couldn't undo it, because my notes have moved since"
        if self.moved:
            source, target, is_copy = self.moved
            if not look(target):
                return None if is_copy or look(source) else "Couldn't undo it, because it isn't there any more"  # or it is back already
            if is_copy and not is_mine(target):
                return self.CHANGED
            if not is_copy and look(source):
                return "Couldn't undo it, because something else is in its old place"
            import worker
            return None if worker.put_back((source, target), is_copy) else "Couldn't undo it"
        if any(look(file) and _read(file) != old and not is_mine(file) for file, old in self.old.items()):
            return self.CHANGED
        return None if all([_put_back(Path(file), old) for file, old in self.old.items()]) else "Couldn't undo it"

    def holds_keys(self):
        """Then it is not written down either. It takes a while for a big file."""
        for note in [note for _, *both in self.notes or [] for note in both if note]:
            if privacy.hide(words := f"{note['name']}\n{note['facts']}") != words:
                return True
        for file, data in self.old.items():
            data = data or b""
            words = data.decode("utf-16" if data[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8", "replace")
            if privacy.hide(words) != words or re.search("password|passwd|secret|credential", Path(file).name, re.I):
                return True
        return False

    def dump(self):
        pack = lambda held: held and {file: None if data is None else base64.b64encode(data).decode() for file, data in held.items()}
        return json.dumps([pack(self.old), pack(self.now), self.notes, self.moved, self.items])

    @classmethod
    def load(cls, words):
        unpack = lambda held: held and {file: None if data is None else base64.b64decode(data) for file, data in held.items()}
        old, now, notes, moved, items = [*json.loads(words), None, None, None][:5]  # older ones have less
        return cls(unpack(old), unpack(now), notes, items, moved=moved)


def _read(file):
    try:
        return Path(file).read_bytes()
    except OSError:
        return None


NONE = "none"


def state(path):
    return look(path) or NONE


def look(path):
    """Its size and when it was written, not what it says: that could be a secret. Of a folder, those of all its files. None if there is nothing."""
    def one(path):
        about = os.lstat(path)
        return f"{about.st_size} {about.st_mtime_ns}"
    try:
        about = [one(path)] if not os.path.isdir(path) or os.path.islink(path) else sorted(
            f"{os.path.relpath(place, path)} {name} {one(os.path.join(place, name))}" for place, _, names in os.walk(path) for name in names if name.lower() not in ("desktop.ini", "thumbs.db"))
    except OSError:
        return None if not os.path.lexists(path) else "?"
    return hashlib.sha256("\n".join([str(path), *about]).encode("utf-8", "surrogatepass")).hexdigest()[:24]


def _put_back(file, old):
    """What it holds now goes into the Recycle Bin, because it may have changed again since."""
    held = _read(file)
    if held == old and (old is not None or not file.exists()):
        return True  # an earlier try got this far
    draft = file.with_name(f".eris-{uuid.uuid4().hex}")
    is_gone = False
    try:
        if old is not None:  # first, so that a full disk costs nothing
            with open(draft, "xb") as new:
                new.write(old)
        if file.exists():
            if not memory.trash(file):
                raise OSError("the Recycle Bin did not take it")
            is_gone = True
        if old is not None:
            files.replace(draft, file)
        return True
    except OSError as problem:
        log.add("an undo failed", problem)
        try:
            if is_gone and held is not None and not file.exists():
                file.write_bytes(held)
            draft.unlink(missing_ok=True)
        except OSError:
            pass
        return False


# How to take back a note or an edit, by the id of its line. Each is also a file, so that it survives a restart.
UNDO_SPACE = 100_000_000
_undo = {}


def _undo_file(id):
    return settings.folder / "undo" / f"{id}.json"


_kept = {file.stem for file in (settings.folder / "undo").glob("*.json")}  # from before


def can_undo(act):
    return act.id in _undo or act.id in _kept


def _keep_undo(id):
    undo = _undo[id]
    if undo.is_secret or sum(len(data or b"") for data in undo.old.values()) > 10_000_000:
        return
    file = _undo_file(id)

    def save():
        if not undo.holds_keys():
            files.save(file, undo.dump())
            _make_room(file.parent)
    files.do(save)


def _make_room(folder):
    for draft in folder.glob("*.tmp"):  # left by a crash
        draft.unlink()
    room = UNDO_SPACE
    for index, file in enumerate(sorted(folder.glob("*.json"), key=lambda file: file.stat().st_mtime, reverse=True)):
        room -= file.stat().st_size
        if room < 0 and index:  # the newest one stays
            file.unlink()
            _kept.discard(file.stem)


def tidy():
    """An undo goes with its line in the list."""
    _forget_undo((set(_undo) | _kept) - {act.id for act in acts})


def _forget_undo(ids):
    for id in ids:
        _undo.pop(id, None)
        _kept.discard(id)
    if ids:
        files.remove(*map(_undo_file, ids))


def add(heard, what, detail="", is_held=False, taking_back=None, level=None, is_private=None, group=None, is_done=False):
    global acts
    note_looks()  # an earlier change of the same file is over
    is_private = is_checking or (privacy.is_on if is_private is None else is_private)
    act = Act(privacy.hide(heard[:10000]), what, privacy.hide(detail[:10000])[:2000], is_held, level, is_private, group=group)
    if taking_back:
        _undo[act.id] = taking_back
        if taking_back.moved:
            act.look = look(taking_back.moved[1])
        elif taking_back.old:
            now = state(taking_back.path)
            act.was, act.look = (NONE, now) if is_done else (now, None)
            if not is_done:
                _expected.append((act.id, taking_back.path, taking_back.use))  # it is about to be written
    acts = [*acts, act]
    if is_private:
        return on_change()
    extra = {id(act) for act in [act for act in acts if not act.is_private][:-LIMIT]}  # private ones must not push out the others
    acts = [act for act in acts if id(act) not in extra]
    tidy()
    _save()
    if taking_back:
        _keep_undo(act.id)


def change_notes(heard, work, is_private=None, group=None):
    """Does something to the notes, and puts it in the list with a way back. Returns what came of it."""
    result, changed = memory.changes(work)
    if changed:
        is_less = sum(not now for _, old, now in changed) > sum(not old for _, old, now in changed)
        if sealed := [(key, old["name"]) for key, old, now in changed if old and now and now["is_private"] and not old["is_private"]]:
            forget_notes(sealed)  # the list still says what it was
        # The list of activity can be read by anyone at this PC, so it doesn't say what is private.
        is_hidden = any(note and note["is_private"] for _, *both in changed for note in both)
        add("Something private" if is_hidden else heard, "Forgot something" if is_less else "Remembered something", "A private note" if is_hidden else ", ".join(sorted((now or old)["name"] for _, old, now in changed)),
            taking_back=Undo({}, notes=changed, is_secret=is_hidden), is_private=is_private, group=group)
    return result


_expected = []  # files that an AI may write now: (id of the line, path, use of the tool). How they look afterwards is noted at the next sign of life from it


def note_looks(of=None, after=None):
    """With a group, that is over. With the uses of tools, only those are."""
    if not _expected:
        return
    known, left, idle, is_new = {act.id: act for act in acts}, [], [], False
    for id, path, use in _expected:
        if act := known.get(id):
            now = state(path)
            if now == act.was and not (of and act.group == of and (after is None or use and use in after)):
                left.append((id, path, use))
                continue
            if now == act.was:
                idle.append(id)
            act.look, is_new = now, is_new or not act.is_private
    _expected[:] = left
    if idle:
        _forget_undo(idle)  # nothing was written, so there is nothing to take back, and what the user does to the file now is not Eris's
    if is_new:
        _save()


def _is_mine(path, act):
    """Whether the file still looks the way this change left it, or only Eris has changed it since."""
    now, seen = state(path), act.look
    if seen:
        later = acts[acts.index(act) + 1:] if act in acts else []
        for one in later:
            if seen != now and one.was == seen:
                seen = one.look or seen
        return seen == now
    try:
        return os.path.getmtime(path) < act.time + 30  # from an older version, or it was closed in the middle
    except OSError:
        return False


def way_back(act):
    """None if it can't be read."""
    try:
        return _undo.get(act.id) or Undo.load(_undo_file(act.id).read_text("utf-8"))
    except (OSError, ValueError, TypeError, AttributeError):
        return None


def take_back(act):
    """None if it worked, or why not."""
    note_looks()
    undo = before = None
    try:
        undo = _undo.get(act.id) or Undo.load(_undo_file(act.id).read_text("utf-8"))
        before = undo.old and state(undo.path)
        problem = undo.run(lambda path: _is_mine(path, act))
    except (OSError, ValueError, TypeError, AttributeError) as reason:
        log.add("an undo could not be read", reason)
        problem = "Couldn't undo it"
    if not problem:
        _forget_undo([act.id])
        on_take_back()
    add(act.heard, problem or f"Undone: {act.what.lower()}", act.detail, is_held=bool(problem), is_private=act.is_private, group=act.group)
    if not problem and undo.old:
        acts[-1].was, acts[-1].look = before, state(undo.path)
        _save()
    return problem


def end_private():
    _keep(lambda act: not act.is_private)


def forget(before):
    _keep(lambda act: act.time >= before)
    _save()


def forget_notes(notes=None):
    """What was changed in the notes can't be taken back any more, and the list doesn't say what it was. All of them, or only these: (key, name)."""
    def is_about(act):
        what = act.what.lower().removeprefix("undone: ")
        is_change = what in ("remembered something", "forgot something")
        if not (is_change or what == "read a note" or what.startswith("held back") and re.search("remember this|forget this|changes to my notes", what)):
            return False
        if notes is None:
            return True
        undo = way_back(act) if is_change and can_undo(act) else None
        keys = {key for key, *_ in (undo and undo.notes) or []}
        return any(key in keys or name.lower() in f"{act.heard}\n{act.detail}".lower() for key, name in notes)
    ids = {act.id for act in acts if is_about(act)}
    _forget_undo(ids)
    _keep(lambda act: act.id not in ids)
    _save()


def _keep(is_wanted):
    global acts
    acts = [act for act in acts if is_wanted(act)]
    tidy()
    on_change()


def clear():
    global acts
    acts = []
    tidy()
    _save()
    files.remove(_file().with_suffix(".damaged"))


def _save():
    files.write(_file(), json.dumps([asdict(act) for act in acts if not act.is_private]))
    on_change()


def title(step):
    return {"PowerShell": "Ran a command", "Bash": "Ran a command", "Write": "Wrote a file", "Edit": "Changed a file", "MultiEdit": "Changed a file",
            "NotebookEdit": "Changed a file", "Read": "Read a file", "Grep": "Searched files", "Glob": "Searched files", "WebSearch": "Searched the web",
            "WebFetch": "Read a web page", "Task": "Started a helper", "Agent": "Started a helper"}.get(step.tool, step.tool)


# For a bug report. It leaves out requests and answers, but an error can name a file.

errors, _times, _parts, _last = [], [], [], 0.0


def error(event, text):
    """The text can say anything, so it stays in memory. The log gets only the event."""
    if text := text.strip():
        log.add(event)
        errors.append(f"{time.strftime('%H:%M:%S')} {text[-1500:]}")
        del errors[:-5]


def began(quiet):
    """How long each part of the last answers took: the wait after the last word, the transcript, the AI and the voice."""
    global _parts, _last
    _parts, _last = [f"waited {min(quiet, 99):.1f} s"], time.monotonic()
    log.add("listened", waited=min(quiet, 99))


def reached(part, is_end=False):
    global _parts, _last
    if not _parts or any(p.startswith(part + " ") for p in _parts):
        return
    took = min(time.monotonic() - _last, 99)
    _parts.append(f"{part} {took:.1f} s")
    log.add("answered", **{part: took})
    _last = time.monotonic()
    if is_end:
        _times.append(", ".join(_parts))
        del _times[:-5]
        _parts = []


def forget_errors():
    global _parts
    _parts = []
    errors.clear(), _times.clear()


def report(version):
    """Slow: call it off the main thread."""
    import provider as ai, updates
    name = settings.get("provider")
    text = "\n".join([f"Eris {updates.version()}, Windows {platform.version()}, Python {platform.python_version()}",
                      f"{ai.title(name)}: {version or 'not found'}, model {settings.get(name + 'Model')}, thinking {settings.get('effort')}, {settings.get('mode')} mode",
                      "Last answers:", *(_times or ["none"]), "Last errors:", *(errors or ["none"]), "Log:", log.recent()])
    return privacy.hide(text).replace(str(Path.home()), "~").replace(os.environ.get("USERNAME") or "\0", "user")


def check():
    """Undo works after a restart, and never costs anything."""
    global acts, on_change, _undo, _kept
    import tempfile
    from unittest import mock
    before = acts, on_change, _undo, _kept, settings.folder

    def bin(file):
        file.unlink()
        return True
    with tempfile.TemporaryDirectory() as place, mock.patch.object(memory, "trash", bin):
        try:
            acts, on_change, _undo, _kept, settings.folder = [], lambda: None, {}, set(), Path(place)
            file = Path(place, "a.txt")
            file.write_bytes(b"new")
            add("x", "Changed a file", "", taking_back=Undo({str(file): b"old"}), is_private=False)
            add("x", "Changed a file", "", taking_back=Undo({str(file): b"key"}, is_secret=True), is_private=False)
            add("x", "Changed a file", "", taking_back=Undo({str(file): b"old"}), is_private=True)
            files.finish()
            assert [saved.stem for saved in Path(place, "undo").iterdir()] == [acts[0].id]
            _undo, _kept = {}, {acts[0].id}  # a restart
            assert [can_undo(act) for act in acts] == [True, False, False]
            take_back(acts[0])
            files.finish()
            assert file.read_bytes() == b"old" and not can_undo(acts[0]) and not list(Path(place, "undo").iterdir()) and acts[-1].what == "Undone: changed a file"
            # A note works after a restart, too. One from when notes were files doesn't, and a failure keeps the undo.
            with mock.patch.object(memory, "folder", lambda: Path(place, "none")):
                change_notes("x", lambda: memory.save(memory.Note("Rex", ["my dog"], "Collie.")), is_private=False)
                files.finish()
                _undo, _kept = {}, {acts[-1].id}
                assert (acts[-1].what, acts[-1].detail) == ("Remembered something", "Rex") and [note.name for note in memory.everything()] == ["Rex"]
                take_back(acts[-1])
                files.finish()
                assert not memory.everything() and acts[-1].what == "Undone: remembered something"
            assert Undo({}, notes=[["k", None, {"name": "Wifi", "facts": "password: hunter2x"}]]).holds_keys()
            _undo_file("old").write_text(json.dumps([{str(file): None}, {str(file): None}]))
            _kept.add("old")
            acts = [*acts, Act("x", "Remembered something", id="old")]
            take_back(acts[-1])
            assert file.exists() and can_undo(acts[-2]) and "have moved" in acts[-1].what
            clear()
            files.finish()
            with mock.patch.object(memory, "trash", lambda file: False):
                assert Undo({str(file): b"x"}).run() and file.read_bytes() == b"old"
            with mock.patch.object(files, "replace", side_effect=PermissionError):
                assert Undo({str(file): b"x"}).run() and file.read_bytes() == b"old" and len(list(Path(place).glob(".eris-*"))) == 0
            for words in (b"password: hunter2x", "password: hunter2x".encode("utf-16")):
                assert Undo({"a": words}).holds_keys()
            assert not Undo({"a": b"old"}).holds_keys()
            with mock.patch(f"{__name__}.UNDO_SPACE", 1):
                for _ in range(3):
                    add("x", "Changed a file", "", taking_back=Undo({str(file): b"old"}), is_private=False)
                files.finish()
            assert len(list(Path(place, "undo").iterdir())) == 1
            clear()
            files.finish()
            assert not list(Path(place, "undo").iterdir())
        finally:
            files.finish()
            memory.close()
            acts, on_change, _undo, _kept, settings.folder = before

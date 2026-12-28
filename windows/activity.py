"""What the assistant did, kept on this PC so the user can look it up later, and what to paste into a bug report."""
import base64, json, os, platform, re, time, uuid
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


def _file():
    return settings.folder / "activity.json"


def _load():
    try:
        saved = [Act(**act) for act in json.loads(_file().read_text("utf-8"))]
        saved = [act for act in saved if isinstance(act.time, (int, float)) and all(isinstance(text, str) for text in (act.heard, act.what, act.detail, act.id)) and act.level in (None, *range(5))]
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


class Undo:
    """The way files were before the assistant changed them: their paths, and what they held (None if they did not exist).
    `now` is what they became. If it is given, one that was changed since stays."""
    def __init__(self, old, now=None, is_secret=False):
        self.old, self.now, self.is_secret = old, now, is_secret  # a secret one is never written down, and only works until the app quits

    def run(self):
        """Why it could not be done, or None."""
        if self.now is not None and any(_read(file) not in (self.now.get(file), old) for file, old in self.old.items()):
            return "Couldn't undo it, because it has changed since"
        return None if all([_put_back(Path(file), old) for file, old in self.old.items()]) else "Couldn't undo it"

    def holds_keys(self):
        """Then it is not written down either. It takes a while for a big file."""
        for file, data in [*self.old.items(), *(self.now or {}).items()]:
            data = data or b""
            words = data.decode("utf-16" if data[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8", "replace")
            if privacy.hide(words) != words or re.search("password|passwd|secret|credential", Path(file).name, re.I):
                return True
        return False

    def dump(self):
        pack = lambda held: held and {file: None if data is None else base64.b64encode(data).decode() for file, data in held.items()}
        return json.dumps([pack(self.old), pack(self.now)])

    @classmethod
    def load(cls, words):
        unpack = lambda held: held and {file: None if data is None else base64.b64decode(data) for file, data in held.items()}
        return cls(*map(unpack, json.loads(words)))


def _read(file):
    try:
        return Path(file).read_bytes()
    except OSError:
        return None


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


def add(heard, what, detail="", is_held=False, taking_back=None, level=None, is_private=None):
    global acts
    is_private = privacy.is_on if is_private is None else is_private
    act = Act(privacy.hide(heard[:10000]), what, privacy.hide(detail[:10000])[:2000], is_held, level, is_private)
    if taking_back:
        _undo[act.id] = taking_back
    acts = [*acts, act]
    if is_private:
        return on_change()
    extra = {id(act) for act in [act for act in acts if not act.is_private][:-LIMIT]}  # private ones must not push out the others
    acts = [act for act in acts if id(act) not in extra]
    tidy()
    _save()
    if taking_back:
        _keep_undo(act.id)


def take_back(act):
    try:
        undo = _undo.get(act.id) or Undo.load(_undo_file(act.id).read_text("utf-8"))
        problem = undo.run()
    except (OSError, ValueError, TypeError, AttributeError) as reason:
        log.add("an undo could not be read", reason)
        problem = "Couldn't undo it"
    if not problem:
        _forget_undo([act.id])
        on_take_back()
    add(act.heard, problem or f"Undone: {act.what.lower()}", act.detail, is_held=bool(problem), is_private=act.is_private)


def end_private():
    _keep(lambda act: not act.is_private)


def forget(before):
    _keep(lambda act: act.time >= before)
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
            # A note that was changed since stays, and a failure keeps the undo.
            add("x", "Remembered something", "", taking_back=Undo({str(file): None}, {str(file): b"other"}), is_private=False)
            take_back(acts[-1])
            assert file.exists() and can_undo(acts[-2]) and "has changed" in acts[-1].what
            with mock.patch.object(memory, "trash", lambda file: False):
                assert Undo({str(file): b"x"}).run() and file.read_bytes() == b"old"
            with mock.patch.object(files, "replace", side_effect=PermissionError):
                assert Undo({str(file): b"x"}).run() and file.read_bytes() == b"old" and len(list(Path(place).glob(".eris-*"))) == 0
            assert Undo({str(file): b"old"}, {str(file): b"other"}).run() is None  # a second try goes on where the first one stopped
            for words in (b"password: hunter2x", "password: hunter2x".encode("utf-16")):
                assert Undo({"a": words}).holds_keys() and Undo({"a": None}, {"a": words}).holds_keys()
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
            acts, on_change, _undo, _kept, settings.folder = before

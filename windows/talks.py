"""The saved conversations: one small file each, only on this PC."""
import json, time, uuid
from dataclasses import asdict, dataclass, field
import files, settings

LIMIT, BREAK = 200, 2 * 60 * 60


@dataclass
class Entry:
    from_user: bool
    text: str
    is_private: bool = False  # it holds something from the calendar or email
    id: str = field(default_factory=lambda: uuid.uuid4().hex)


@dataclass
class Talk:
    id: str
    entries: list
    updated: float = field(default_factory=time.time)

    @property
    def title(self):
        return next((e for e in self.entries if e.from_user), self.entries[0]).text

    def contains(self, words):
        return any(words.lower() in e.text.lower() for e in self.entries)


def folder():
    return settings.folder / "conversations"


def _file(id):
    return folder() / f"{id}.json"


def load():
    talks = []
    for file in folder().glob("*.json"):
        try:
            saved = json.loads(file.read_text("utf-8"))
            talk = Talk(saved["id"], [Entry(**entry) for entry in saved["entries"]], float(saved["updated"]))
        except (OSError, ValueError, TypeError, KeyError):
            continue
        if talk.id == file.stem and talk.entries and all(isinstance(entry.text, str) and isinstance(entry.id, str) for entry in talk.entries):
            talks.append(talk)
    return sorted(talks, key=lambda talk: -talk.updated)


everything = load()  # the latest first
on_change = lambda: None
current = uuid.uuid4().hex  # the file that what is on screen belongs to
screen = uuid.uuid4().hex  # stays the same until another conversation is on screen
_shown, _unsaved, _last = [], set(), 0.0  # _unsaved: entries that must not be saved


def is_old():
    """After a long break the next request starts a new conversation."""
    return bool(_shown) and time.time() - _last > BREAK


def keep(log):
    """Call this whenever the conversation on screen may have changed."""
    global _shown, _last
    ids = [entry.id for entry in log]
    if ids == _shown:
        return
    _shown, _last = ids, time.time()
    if not settings.get("saveTalks"):
        return _leave_shown_out()
    entries = [entry for entry in log if entry.id not in _unsaved]
    if any(entry.from_user for entry in entries):
        _save(Talk(current, entries))


def add(entry, id):
    """An answer that came after another conversation was opened still goes where it was asked."""
    talk = next((t for t in everything if t.id == id), None)
    if talk and settings.get("saveTalks"):  # it may have been deleted meanwhile
        _save(Talk(id, [*talk.entries, entry]))


def _save(talk):
    global everything
    everything = [talk, *(t for t in everything if t.id != talk.id)]
    files.write(_file(talk.id), json.dumps(asdict(talk), ensure_ascii=False))
    files.remove(*(_file(t.id) for t in everything[LIMIT:]))
    everything = everything[:LIMIT]
    on_change()


def _leave_shown_out():
    """What is on screen now is never saved; what follows is, as a conversation of its own."""
    global current
    _unsaved.update(_shown)
    current = uuid.uuid4().hex


def leave_out(entry):
    _unsaved.add(entry.id)


def start_new():
    global current, screen, _shown, _unsaved
    current, screen, _shown, _unsaved = uuid.uuid4().hex, uuid.uuid4().hex, [], set()


def open(talk):
    """Goes on with an earlier one. Set the log to its entries afterwards."""
    global current, _shown
    start_new()
    current, _shown = talk.id, [entry.id for entry in talk.entries]
    touch()


def touch():
    """The user chose to go on with what is on screen, however old it is."""
    global _last
    _last = time.time()


def delete(gone):
    global everything
    ids = {talk.id for talk in gone}
    is_all = len(ids) == len(everything)
    if current in ids:
        _leave_shown_out()
    everything = [t for t in everything if t.id not in ids]
    files.finish()  # what is still being saved has to be there to be found
    files.remove(*(folder().glob("*.json") if is_all else map(_file, ids)))  # all: damaged ones too
    on_change()


def check():
    import tempfile
    from pathlib import Path
    global everything
    before = settings.folder, dict(settings._values), everything
    with tempfile.TemporaryDirectory() as place:
        settings.folder, everything = Path(place), []
        try:
            settings._values["saveTalks"] = True
            start_new()
            log = [Entry(False, "Hi, I'm Eris.")]
            keep(log)
            assert not everything  # nothing was asked yet
            log.append(Entry(True, "How tall is Big Ben?"))
            keep(log)
            files.finish()
            assert [t.title for t in load()] == ["How tall is Big Ben?"] and everything[0].contains("big ben")
            settings._values["saveTalks"] = False
            log.append(Entry(True, "a secret"))
            keep(log)
            settings._values["saveTalks"] = True
            log.append(Entry(True, "And the Shard?"))
            keep(log)
            files.finish()
            assert sorted(len(t.entries) for t in load()) == [1, 2] and not any(t.contains("secret") for t in load())
            first = everything[-1]
            add(Entry(False, "96 metres."), first.id)  # a late answer
            assert everything[0].id == first.id and len(everything[0].entries) == 3
            (folder() / "damaged.json").write_text("damaged")
            delete(everything)
            files.finish()
            assert not list(folder().iterdir())
            late = Entry(False, "310 metres.")
            leave_out(late)
            keep([*log, late])
            files.finish()
            assert not load()  # what was deleted doesn't come back with the next answer
        finally:
            files.finish()
            settings.folder, settings._values, everything = before
            start_new()

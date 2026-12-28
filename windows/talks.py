"""The saved conversations: one small file each, only on this PC."""
import json, time, uuid
from dataclasses import asdict, dataclass, field
import files, privacy, settings

LIMIT, BREAK = 200, 2 * 60 * 60


@dataclass
class Entry:
    from_user: bool
    text: str
    is_private: bool = False  # it holds something from the calendar or email
    is_secret: bool = field(default=False, kw_only=True)  # it may hold something from a private note that never left this PC
    id: str = field(default_factory=lambda: uuid.uuid4().hex)


@dataclass
class Talk:
    id: str
    entries: list
    updated: float = field(default_factory=time.time)
    sessions: list = field(default_factory=list)  # of Claude Code, which keeps copies of its own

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
            talk = Talk(saved["id"], [Entry(**entry) for entry in saved["entries"]], float(saved["updated"]), [id for id in saved.get("sessions") or [] if isinstance(id, str)])
        except (OSError, ValueError, TypeError, KeyError):
            continue
        if talk.id == file.stem and talk.entries and all(isinstance(entry.text, str) and isinstance(entry.id, str) for entry in talk.entries):
            talks.append(talk)
    return sorted(talks, key=lambda talk: -talk.updated)


everything = load()  # the latest first
on_change = lambda: None
on_delete = lambda sessions: None
on_failure = lambda problem: None  # not called on the main thread
_is_failing = False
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
    if not privacy.keeps_talks():
        return _leave_shown_out()
    entries = [entry for entry in log if entry.id not in _unsaved]
    if any(entry.from_user for entry in entries):
        _save(Talk(current, entries, sessions=next((t.sessions for t in everything if t.id == current), [])))


def add(entry, id):
    """An answer that came after another conversation was opened still goes where it was asked."""
    talk = next((t for t in everything if t.id == id), None)
    if talk and settings.get("saveTalks"):  # it may have been deleted meanwhile
        _save(Talk(id, [*talk.entries, entry], sessions=talk.sessions))


def add_session(session, id):
    """What Claude Code calls it, so that its copy can go along. If the conversation is gone already, the copy goes now."""
    talk = next((t for t in everything if t.id == id), None)
    if not talk:
        privacy.forget([session])
    elif session not in talk.sessions:
        _save(Talk(id, talk.entries, talk.updated, [*talk.sessions, session]))


def _save(talk):
    global everything
    everything = [talk, *(t for t in everything if t.id != talk.id)]
    gone = everything[LIMIT:]
    old = [_file(t.id) for t in gone]
    files.write(_file(talk.id), json.dumps(asdict(talk), ensure_ascii=False), lambda problem: _saved(problem, old))
    everything = everything[:LIMIT]
    privacy.forget([id for t in gone for id in t.sessions])
    on_change()


def _saved(problem, old):
    """Tells the user once, until it works again, because it is saved after every sentence."""
    global _is_failing
    was_failing, _is_failing = _is_failing, bool(problem)
    if problem and not was_failing:
        on_failure(problem)
    if not problem:  # a full disk must not cost an old one as well
        files.remove(*old)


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


def delete(gone, is_all=False):
    """is_all also removes damaged files."""
    global everything
    ids, sessions = {talk.id for talk in gone}, [id for talk in gone for id in talk.sessions]
    if current in ids:
        _leave_shown_out()
    everything = [t for t in everything if t.id not in ids]
    files.finish()  # what is still being saved has to be there to be found
    files.remove(*(folder().glob("*.json") if is_all else map(_file, ids)))
    privacy.forget(sessions)
    on_delete(sessions)
    on_change()


def check():
    import tempfile
    from pathlib import Path
    from unittest import mock
    global everything, on_failure, _is_failing
    before, told_by = (settings.folder, dict(settings._values), everything), on_failure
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
            delete(everything, is_all=True)
            files.finish()
            assert not list(folder().iterdir())
            late = Entry(False, "310 metres.")
            leave_out(late)
            keep([*log, late])
            files.finish()
            assert not load()  # what was deleted doesn't come back with the next answer
            told, on_failure = [], lambda problem: told.append(problem)
            blocked, works = Path(place) / "blocked", Path(place) / "works"
            blocked.write_text("")  # a file where a folder should be, so nothing can be saved in it
            for settings.folder, count in ((blocked, 1), (blocked, 1), (works, 1), (blocked, 2)):
                keep([Entry(True, "Hello.")])
                files.finish()
                assert len(told) == count, told
            with mock.patch(f"{__name__}.LIMIT", 1):
                settings.folder = works
                kept = set(folder().iterdir())
                with mock.patch.object(files, "save", side_effect=OSError):
                    start_new(), keep([Entry(True, "Hello.")])
                    files.finish()
                assert kept and set(folder().iterdir()) == kept, "a failed save removed an old one"
                everything = load()  # the next start
                start_new(), keep([Entry(True, "Hello.")])
                files.finish()
                assert len(list(folder().iterdir())) == 1
        finally:
            files.finish()
            settings.folder, settings._values, everything = before
            on_failure, _is_failing = told_by, False
            start_new()

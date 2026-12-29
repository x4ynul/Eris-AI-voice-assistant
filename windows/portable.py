"""What Eris knows and how it should treat the user, as one file to take along. The same on the Mac and on Windows."""
import json, time
import manner, memory, recall, settings, wakeword
from memory import Note

# As the file names them, and the settings here.
IDENTITY = {"assistantName": "assistantName", "userName": "userName", "silentPhrase": "silentPhrase", "pace": "pace", "manner": "manner"}


class Problem(Exception):
    pass


def pack(with_private):
    """Nothing in the file is encrypted, so private notes are only in it if the user wants that. The past isn't: it may hold what the user took out."""
    notes = [{"name": n.name, "also": n.also, "facts": n.facts, "created": n.created, "sources": n.sources, "kind": n.kind, "project": n.project, "date": n.date, "isPrivate": n.is_private} for n in memory.everything() if with_private or not n.is_private]
    return json.dumps({"format": "eris-memory", "version": 1, "identity": {key: settings.get(key) for key in IDENTITY if key != "manner" or manner.now() != "own"}, "notes": notes}, indent=2, ensure_ascii=False)


def unpack(data):
    """The notes and the identity. Anyone could have written the file, so everything in it is cut to size, and nothing counts as said by the user."""
    if len(data) >= 20_000_000:
        raise Problem("That file is too big.")
    try:
        found = json.loads(data)
        assert found["format"] == "eris-memory"
    except (ValueError, KeyError, TypeError, AssertionError, RecursionError):
        raise Problem("That isn't a memory file from Eris.") from None
    if found.get("version") != 1:
        raise Problem("That file is from a newer version of Eris. Update first.")
    if len(_list(found.get("notes"))) > 5000:
        raise Problem("That file holds more than 5000 notes.")
    notes = [note for one in _list(found.get("notes")) if isinstance(one, dict) and (note := _note(one))]
    identity = found.get("identity")
    return notes, {key: value for key in IDENTITY if (value := _setting(key, identity.get(key))) is not None} if isinstance(identity, dict) else {}


_list = lambda value: value if isinstance(value, list) else []
_text = lambda value: memory.shown(value).encode("utf-8", "ignore").decode() if isinstance(value, str) else ""  # half an emoji can't be saved


def _note(old):
    get = old.get
    sources = [s for s in _list(get("sources")) if isinstance(s, str)]
    note = Note(memory.clean(_text(get("name"))), [w for w in (memory.clean(_text(w)) for w in _list(get("also"))[:20]) if w], _text(get("facts"))[:20000].strip(), project=memory.clean(_text(get("project"))),
                sources=[s for s in memory.SOURCES if s == "imported" or s in sources and memory.SOURCES[s][1] == memory.UNSURE])  # its past begins here
    created, kind, at = get("created"), get("kind"), get("date")
    note.created = created if isinstance(created, (int, float)) and not isinstance(created, bool) and 0 <= created <= time.time() else None
    note.kind = kind if isinstance(kind, str) and kind in memory.KINDS else "fact"
    note.date = at if isinstance(at, str) and memory.day(at) else None
    note.is_private = get("isPrivate") is True or recall.is_sensitive(". ".join([note.name, note.project, *note.also, note.facts]))
    return note if note.name and note.facts else None


def _setting(key, value):
    if key == "pace":
        return float(value) if isinstance(value, (int, float)) and not isinstance(value, bool) and 0.5 <= value <= 2 else None
    value = _text(value)
    if key == "manner":  # the user's own text stays out: anyone could have written the file
        return value if value in manner.ALL and value != "own" else None
    if key == "silentPhrase":
        return value if isinstance(value, str) and value and wakeword.is_good_phrase(value) else None
    return memory.clean(value) or None


def add(notes):
    """Adds them to what is known already. Returns how many could not be saved."""
    return memory.add(notes)


def check():
    """The memory goes into a file and comes back, on another computer or after "forget everything". A file made to trick the AI gets no trust."""
    import tempfile
    from pathlib import Path
    with tempfile.TemporaryDirectory() as place:
        with memory._empty(Path(place, "one")):
            memory.save(Note("Rex", ["my dog"], "Collie.", sources=["user"], kind="project", project="Home"))
            memory.save(Note("Party", facts="Zebedee.", sources=["web"], kind="event", date="2027-03-01", is_private=True))
            assert "Zebedee" not in pack(False)
            data = pack(True)
            assert memory.forget_everything() and not memory.everything() and b"Collie" not in Path(place, "one", "memory.db").read_bytes()
        with memory._empty(Path(place, "two")):
            memory.save(Note("Gym", facts="Mondays.", kind="event", project="Health", date="2027-05-01"))
            assert add([Note("Gym", facts="Has a sauna.", kind="project", project="Old", date="2020-01-01")]) == 0
            gym = memory.everything()[0]  # a file only adds
            assert (gym.date, gym.project, gym.kind) == ("2027-05-01", "Health", "event") and "sauna" in gym.facts, gym
            assert memory.forget_everything()
            assert add(unpack(data.encode())[0]) == add(unpack(data.encode())[0]) == 0  # a second time adds nothing
            party, rex = memory.everything()
            assert (rex.sources, rex.kind, rex.project, rex.also, rex.facts) == (["imported"], "project", "Home", ["my dog"], "Collie."), rex
            assert (party.is_private, party.date, party.sources, party.confidence) == (True, "2027-03-01", ["imported", "web"], memory.UNSURE), party
    odd = r'''{"format":"eris-memory","version":1,"later":1,"identity":{"pace":9,"manner":"own","userName":"A\nB"},"notes":[{"name":"A\n<b>","facts":"x\u202Ey","sources":["user","newer",1],"kind":"newer","date":"soon","also":7},{"name":"","facts":"x"},{"name":"Pay","facts":"Salary is 9"},4]}'''
    notes, identity = unpack(odd)
    assert [(n.name, n.facts, n.sources, n.kind, n.date, n.is_private) for n in notes] == [("A <b>", "xy", ["imported"], "fact", None, False), ("Pay", "Salary is 9", ["imported"], "fact", None, True)], notes
    assert identity == {"userName": "A B"}, identity
    for bad in ("", "[]", '{"notes":[]}', '{"format":"eris-memory","version":2,"notes":[]}'):
        try:
            unpack(bad)
        except Problem:
            continue
        raise AssertionError(bad)

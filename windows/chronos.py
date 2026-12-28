"""What the user wants to find again: workspaces, decisions and bookmarks. The same as in Sources/Chronos.swift.

One SQLite file that only the app opens. Nothing gets here by itself: each one was asked for."""
import sqlite3, time, uuid
from dataclasses import dataclass, field
import log, privacy, settings

MOST = {"workspace": 50, "decision": 500, "bookmark": 500}
LARGEST = 100_000  # letters in one body
on_change = lambda: None
on_failure = lambda problem: None
_database = _place = None


@dataclass
class Item:
    kind: str
    name: str  # what the user calls it, or what was decided
    body: str = ""  # as the kind needs it
    project: str = ""  # the name of a project in the memory
    at: float = field(default_factory=time.time)
    id: str = field(default_factory=lambda: str(uuid.uuid4()))


def _file():
    return settings.folder / "chronos.db"


def _open():
    global _database, _place
    file = _file()
    if _database and _place == file:
        return _database
    close()
    file.parent.mkdir(parents=True, exist_ok=True)
    new = sqlite3.connect(file, timeout=2)
    try:
        with new:
            new.execute("pragma secure_delete = on")
            new.execute("create table if not exists items (id text primary key, kind text not null, name text not null, body text not null, project text not null, at real not null)")
    except BaseException:
        new.close()
        raise
    _database, _place = new, file
    return new


def close():
    global _database
    if _database:
        _database.close()
    _database = None


def everything(kind=None):
    """The latest first."""
    if not _file().exists():
        return []
    try:
        rows = _open().execute("select kind, name, body, project, at, id from items order by at desc").fetchall()
    except (sqlite3.Error, OSError) as problem:
        log.add("what to find again could not be read", problem)
        return []
    return [Item(*row) for row in rows if row[0] in MOST and kind in (None, row[0])]


def keep(item):
    """None if it worked, or why not. One with the same id is replaced. When it is full nothing old is thrown away: the user decides."""
    if privacy.is_on:
        return "This is a private session, so I can't keep that."
    if not item.name.strip():
        return "It needs a name."
    if len(item.body) > LARGEST:
        return "That is too much to keep."
    same = everything(item.kind)
    if len(same) >= MOST[item.kind] and all(one.id != item.id for one in same):
        return f"I already keep {MOST[item.kind]} {item.kind}s. Delete one first."
    return None if _write(lambda database: database.execute("insert or replace into items values (?, ?, ?, ?, ?, ?)", (item.id, item.kind, item.name, item.body, item.project, item.at))) else "I couldn't save it."


def delete(ids):
    return _write(lambda database: database.executemany("delete from items where id = ?", [(id,) for id in ids]))


def _write(work):
    try:
        database = _open()
        with database:
            work(database)
    except (sqlite3.Error, OSError, ValueError) as problem:
        log.add("something to find again was not saved", problem)
        on_failure("I couldn't save that. The disk may be full, or another program may be using my files.")
        return False
    on_change()
    return True


def check():
    import tempfile
    from pathlib import Path
    from unittest import mock
    with tempfile.TemporaryDirectory() as place, mock.patch.object(settings, "folder", Path(place)), mock.patch(f"{__name__}.on_change", lambda: None), mock.patch(f"{__name__}.on_failure", lambda _: None):
        try:
            assert not everything() and keep(Item("decision", " ")) and keep(Item("bookmark", "a", "x" * (LARGEST + 1)))
            one = Item("workspace", "Podcast", "{}", "Podcast", 1)
            assert keep(one) is None and keep(Item("decision", "Blue", at=2)) is None and [item.name for item in everything()] == ["Blue", "Podcast"]
            one.name = "Studio"
            assert keep(one) is None and everything("workspace") == [one]
            for i in range(1, MOST["workspace"]):
                assert keep(Item("workspace", str(i))) is None
            assert keep(Item("workspace", "more")) and keep(one) is None  # full, but nothing was thrown away
            assert delete([one.id]) and one not in everything() and keep(Item("workspace", "more")) is None
        finally:
            close()

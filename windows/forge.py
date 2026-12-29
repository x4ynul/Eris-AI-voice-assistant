"""The skills, what they are doing right now, and the timers: one SQLite file that only the app opens. The same as in Sources/Forge.swift.

A skill runs only as the user approved it: any other text, whoever wrote it, waits for a new approval. Used on the main thread only."""
import hashlib, re, sqlite3, time
from datetime import datetime
from dataclasses import dataclass
import guard, log, privacy, quick, recall, settings, skill, wakeword

on_change = lambda: None
on_failure = lambda text: None
_database, _place, _cache = None, None, None


@dataclass
class Kept:
    skill: skill.Skill
    approved: str | None  # the text the user has said yes to
    is_on: bool
    origin: str  # "you", "ai" or "imported"
    changed: float
    fired: float  # when it was started by itself last

    @property
    def id(self):
        return self.skill.id

    @property
    def is_approved(self):
        return self.approved == self.skill.body

    @property
    def is_ready(self):
        return self.is_approved and self.is_on


def _file():
    return settings.folder / "forge.db"


def _open():
    global _database, _place, _cache
    file = _file()
    if _database and _place == file:
        return _database
    close()
    file.parent.mkdir(parents=True, exist_ok=True)
    new = sqlite3.connect(file, timeout=2)
    try:
        with new:
            new.execute("pragma secure_delete = on")
            for table in ("skills (id text primary key, body text not null, approved text, isOn real not null, origin text not null, changed real not null, fired real not null)",
                          "versions (id text not null, at real not null, body text not null)", "runs (id text primary key, body text not null)",
                          "timers (ends real not null, seconds real not null, name text not null)", "landed (id text not null, file text not null)", "wishes (key text not null, at real not null)"):
                new.execute(f"create table if not exists {table}")
    except BaseException:
        new.close()
        raise
    _database, _place = new, file
    return new


def close():
    global _database, _cache
    if _database:
        _database.close()
    _database = _cache = None


def write(what, work):
    """All of it, or nothing. Returns whether it worked; if not, the user hears why."""
    try:
        database = _open()
        with database:
            work(database)
        return True
    except (sqlite3.Error, OSError, ValueError) as problem:
        log.add("the skills were not saved", problem)
        on_failure(f"I couldn't save {what}. The disk may be full, or another program may be using my files.")
        return False


def _rows(query, *values):
    if not _file().exists():
        return []  # whoever has no skills has no file
    try:
        return _open().execute(query, values).fetchall()
    except (sqlite3.Error, OSError) as problem:
        log.add("the skills could not be read", problem)
        return []


# Skills

def _read(body):
    try:
        return skill.read(body, is_kept=True)
    except skill.Problem:
        return None


def everything():
    global _cache
    if _cache is None or _place != _file():
        found = [(_read(body), *rest) for body, *rest in _rows("select body, approved, isOn, origin, changed, fired from skills order by changed desc")]
        _cache = [Kept(one, approved, is_on != 0, origin, changed, fired) for one, approved, is_on, origin, changed, fired in found if one]
    return _cache


def named(name):
    id, said = skill.id_for(name), wakeword.words(name)
    return next((one for one in everything() if one.id == id), None) or next((one for one in everything() if wakeword.words(one.skill.name) == said), None)


def by_id(id):
    return next((one for one in everything() if one.id == id), None)


def save(new, origin, is_approved, replacing=None):
    """Keeps the old version. is_approved only if the user has just seen all of it and said yes with their own hand."""
    now, body = time.time(), new.body
    before, gone = by_id(new.id), by_id(replacing) if replacing != new.id else None

    def work(database):
        for one in filter(None, (before, gone)):
            if one.skill.body != body:
                database.execute("insert into versions values (?, ?, ?)", (new.id, now, one.skill.body))
        if gone:  # renamed: its history comes along
            database.execute("update versions set id = ? where id = ?", (new.id, gone.id))
            database.execute("delete from skills where id = ?", (gone.id,))
        database.execute("delete from versions where id = ? and at not in (select at from versions where id = ? order by at desc limit 20)", (new.id, new.id))
        old = before or gone
        database.execute("insert or replace into skills values (?, ?, ?, ?, ?, ?, ?)",
                         (new.id, body, body if is_approved else before and before.approved, 0.0 if old and not old.is_on else 1.0, origin, now, now))
    return _change("the skill", work)


def turn(id, is_on):
    return _change("the skill", lambda database: database.execute("update skills set isOn = ?, fired = ? where id = ?", (float(is_on), time.time(), id)))


def approve(kept):
    """Only for a hand on a button or the key, and only for the text that was on screen."""
    return _change("the skill", lambda database: database.execute("update skills set approved = body, fired = ? where id = ? and body = ?", (time.time(), kept.id, kept.skill.body)))


def delete(id):
    def work(database):
        database.execute("delete from skills where id = ?", (id,))
        database.execute("delete from versions where id = ?", (id,))
    return _change("that the skill is gone", work)


def versions(id):
    """[(when, skill)], the latest first."""
    return [(at, one) for at, one in ((at, _read(body)) for at, body in _rows("select at, body from versions where id = ? order by at desc", id)) if one]


def fired(id, at):
    """Noted before it starts, so that it can't start twice for the same time."""
    global _cache
    works = write("when the skill ran", lambda database: database.execute("update skills set fired = ? where id = ?", (at, id)))
    _cache = None
    return works


def _change(what, work):
    global _cache
    works = write(what, work)
    _cache = None
    on_change()
    return works


# What a step may do

def knows(command):
    return wakeword.wants_silence(command) is not None or quick.commands_in(command) is not None


def _step(command):
    return guard.Step("1", "PowerShell", {"command": command})


def verdict(command, is_filled):
    """What the rules ask about a command line, or None. What was filled in could come from a page or a file, so then they are as strict as after reading one."""
    return guard.verdict(_step(command), after_web=is_filled, after_files=is_filled)


def level(command, concern):
    return guard.level(_step(command), concern)


def is_boxed(command, concern, is_filled):
    import box
    return concern == guard.UNKNOWN and not is_filled and box.takes(command)


def covers(command, concern, is_filled):
    """The approval of a skill covers what only changes ordinary files, and only word for word. The rest is asked each time, also what replaces a file, or could: what it holds by then nobody has seen."""
    return not is_filled and "replace" not in concern and concern != "change your files" and level(command, concern) <= 2


def covers_files(step):
    """Where files go has to be known, and what is moved has to come from a folder the user has seen in the skill."""
    is_listed = set(skill.placeholders(step.each)) <= {"file", "files"} and bool(re.match(r"~|[A-Za-z]:|/|\{\{", step.each))
    return not skill.placeholders(step.to) and all(name in ("file", "files") or name == "item" and is_listed for name in skill.placeholders(step.text))


def need(step, whole):
    """In a few words, for the one who approves it. None if it needs nothing."""
    if step.act == "run":
        is_filled, command = bool(step.placeholders), skill.fill(step.text, lambda name: "x", is_command=True)
        if not (concern := verdict(command, is_filled)):
            return None
        if is_boxed(command, concern, is_filled):
            return "in the box: no internet, writes only in Eris's own folder"
        return f"{'allowed by approving this' if covers(command, concern, is_filled) else 'asks you each time'}: {concern}"
    if step.act in ("move", "copy"):
        return f"allowed by approving this: {step.act} files, without replacing any" if covers_files(step) else f"asks you each time: {step.act} files"
    if step.act == "ai":
        return "uses your AI; what it does is checked as always"
    if step.act == "use":
        other = named(step.text)
        return None if other and other.is_ready else "that skill isn't approved yet"
    return None


# Work in progress

def runs():
    return [body for body, in _rows("select body from runs order by rowid")]


def keep_run(id, body):
    return write("how far the skill got", lambda database: database.execute("insert into runs values (?, ?) on conflict (id) do update set body = excluded.body", (id, body)))


def drop_run(id):
    return write("that the skill is done", lambda database: database.execute("delete from runs where id = ?", (id,)))


def landed():
    """Files that a skill has yet to see: its id and the file."""
    return _rows("select id, file from landed order by rowid")


def keep_landed(files):
    def work(database):
        database.execute("delete from landed")
        database.executemany("insert into landed values (?, ?)", files)
    return write("which files are still to do", work)


# Timers

def timers():
    return _rows("select ends, seconds, name from timers order by ends")


def keep_timers(running):
    def work(database):
        database.execute("delete from timers")
        database.executemany("insert into timers values (?, ?, ?)", running)
    return write("the timers", work)


# Asking for the same again

def routine(id, now=None):
    """Once, when the user started a skill at about the same time on three days within two weeks: when it could start by itself."""
    import ahead  # it needs this module
    now, key = now or time.time(), hashlib.sha256(f"routine {id}".encode()).hexdigest()
    if privacy.is_on:
        return None
    try:
        database = _open()
        with database:
            if database.execute("select 1 from wishes where key = ? and at < 0", (key,)).fetchone():
                return None  # offered before
            database.execute("insert into wishes values (?, ?)", (key, now))
            starts = [datetime.fromtimestamp(at) for at, in database.execute("select at from wishes where key = ? and at > ?", (key, now - 14 * 86400))]
            if found := ahead.routine(starts, datetime.fromtimestamp(now)):
                database.execute("delete from wishes where key = ?", (key,))
                database.execute("insert into wishes values (?, -1)", (key,))
            return found
    except (sqlite3.Error, OSError):
        return None  # only an offer less


def is_habit(request, now=None):
    """True once, when the same words came for the third time in two weeks. Only a fingerprint of them is kept."""
    said, now = wakeword.remainder(request), now or time.time()
    if not settings.get("suggestSkills") or privacy.is_on or len(said.split()) < 3 or recall.is_sensitive(request) or recall.wants_private(request):
        return False
    key = hashlib.sha256(said.encode()).hexdigest()
    try:
        database = _open()
        with database:
            database.execute("delete from wishes where at < ? and at > 0", (now - 14 * 86400,))
            if database.execute("select 1 from wishes where key = ? and at < 0", (key,)).fetchone():
                return False  # offered before
            database.execute("insert into wishes values (?, ?)", (key, now))
            if database.execute("select count(*) from wishes where key = ?", (key,)).fetchone()[0] < 3:
                return False
            database.execute("delete from wishes where key = ?", (key,))
            database.execute("insert into wishes values (?, -1)", (key,))
            return True
    except (sqlite3.Error, OSError):
        return False  # only an offer less


def check():
    """Saving, approving, versions and starting by name, in a place of its own."""
    import tempfile
    from pathlib import Path
    from unittest import mock
    import memory, teach
    from skill import Skill, Step
    with tempfile.TemporaryDirectory() as place, mock.patch.object(settings, "folder", Path(place)), mock.patch.dict(globals(), on_change=lambda: None), mock.patch.dict(settings._values, suggestSkills=True, assistantName="Eris"):
        try:
            film = Skill("Movie time", [Step("say", "Enjoy")], phrases=["movie time"])
            assert not everything() and teach.wish("movie time") is None and not _file().exists()
            assert save(film, "ai", False) and not everything()[0].is_ready and teach.wish("movie time") is None
            approve(everything()[0])
            assert everything()[0].is_ready and teach.wish("Eris, movie time.") == ("run", "movie-time", {}) == teach.wish("run movie time please")
            # Another text isn't what was approved, whoever changed it.
            film.steps = [Step("run", "rm ~/Documents/a")]
            assert save(film, "ai", False) and not everything()[0].is_approved and teach.wish("movie time") is None
            seen = everything()[0]
            write("a test", lambda database: database.execute("update skills set body = replace(body, 'Documents', 'Desktop')"))
            close()
            approve(seen)  # it is not what was on screen
            assert not everything()[0].is_approved and [one.steps[0].act for _, one in versions("movie-time")] == ["say"]
            # A new name takes the history along.
            other = versions("movie-time")[0][1]
            other.name, other.id = "Film night", "film-night"
            assert save(other, "you", True, replacing="movie-time") and [one.id for one in everything()] == ["film-night"] and len(versions("film-night")) == 2 and everything()[0].is_ready
            assert teach.clash(Skill("B", other.steps, phrases=["Movie time!"])) and not teach.clash(other)
            for said, wish in (("switch off the film night skill", ("turn", "film-night", False)), ("delete the film night skill", ("delete", "film-night")), ("try the film night skill", ("rehearse", "film-night"))):
                assert teach.wish(said) == wish, said
            turn("film-night", False)
            assert teach.wish("movie time") is None
            delete("film-night")
            assert not everything() and not versions("film-night")
            save(Skill("Weather", [Step("say", "{{city}}")], phrases=["weather in {{city}} on {{day}}"]), "you", True)
            assert teach.wish("Weather in New York on Friday") == ("run", "weather", {"city": "new york", "day": "friday"})
            # What the AI writes is taken out of what is said.
            reply = 'Here you go. <skill>{"name": "A"}</skill>'
            for text in (reply, 'Here you go. <skill>{"na', "Here you go. <ski", "Here you go. <skill onc"):
                assert memory.visible(text) == "Here you go. ", text
            assert teach.draft(reply) == ('{"name": "A"}', False) and teach.draft("<skill once>{}</skill>") == ("{}", True)
            agent = teach.unpack(b"---\r\nname: pdf-helper\r\ndescription: Reads PDFs\r\n---\r\n\r\n# How\r\nRead it.")
            assert (agent.name, agent.about, [step.act for step in agent.steps]) == ("Pdf helper", "Reads PDFs", ["ai"])
            # The third time is a habit, once.
            assert [routine("a", 1.7e9 + day * 86400) is not None for day in range(5)] == [False, False, True, False, False]
            assert [is_habit("Show me the train times home", 1e9 + day * 86400) for day in range(6)] == [False, False, True, False, False, False] and not is_habit("Stop now")
            assert b"train" not in _file().read_bytes()
            # What approving covers.
            move = lambda text, to, each="": covers_files(Step("move", text, to, each=each))
            assert move("{{item}}", "~/b", "~/a/*.pdf") and move("{{item}}", "~/b", "{{files}}") and not move("{{last}}", "~/b") and not move("~/a", "~/{{last}}") and not move("{{item}}", "~/b", "{{last}}")
            assert covers("ac a", "change a file outside my folder", False) and not covers("ac a", "change a file outside my folder", True) and not covers("ni a -force", "change your files", False) and not covers("mv a b", guard.REPLACE, False) and not covers("rm a", "delete something", False)
            assert need(Step("run", "git push"), film).startswith("asks you each time") and need(Step("run", "Get-Date"), film) is None
            assert "Read it all" in Skill("A", [Step("ai", "{{task}}")], inputs=[skill.Input("task", value="Read it all")]).words
            # Timers outlast the app.
            timers = quick.Timers(lambda name: None)
            assert not timers.load()
            timers.start(600, "pasta")
            timers.start(1200, "tea")
            timers.cancel("tea")
            later = quick.Timers(lambda name: None)
            assert not later.load() and "left" in later.left("pasta") and "no tea timer" in later.left("tea")
            assert quick.Timers(None).load(time.time() + 700)[0].startswith("Your pasta timer was up at") and not quick.Timers(None).load()
        finally:
            close()


def check_shared(file):
    """The same cases hold both systems to the same form and the same understanding."""
    import json, tempfile
    from pathlib import Path
    from unittest import mock
    import teach
    cases = json.loads(file.read_text(encoding="utf-8"))
    assert set(cases) == {"good", "bad", "learned", "design", "plan", "remember", "show", "none"} and all(cases.values())
    with tempfile.TemporaryDirectory() as place, mock.patch.object(settings, "folder", Path(place)):
        for one in cases["good"]:
            found = skill.read(one)
            assert skill.read(found.body) == found == skill.read(found.file) and skill.read(found.file).body == found.body, found.name
        for one in cases["bad"]:
            try:
                skill.read(one["skill"])
            except skill.Problem:
                continue
            raise AssertionError(f"this skill should be refused: {one['why']}")
        for one in cases["learned"]:
            wish = teach.wish(one["said"])
            assert wish and wish[0] == "learn", f"{one['said']}: {wish}"
            right = skill.read({"name": "x", "steps": one["steps"], **({"schedule": one["schedule"]} if "schedule" in one else {}), **({"phrases": [one["phrase"]]} if "phrase" in one else {})})
            assert (wish[1].steps, wish[1].schedule, wish[1].phrases) == (right.steps, right.schedule, right.phrases), f"{one['said']}: {wish[1].body}"
        for kind in ("design", "plan", "show"):
            for said in cases[kind]:
                assert teach.wish(said) == (kind,), f"{said}: {teach.wish(said)}"
        for said, name in cases["remember"]:
            assert teach.wish(said) == ("remember", name), f"{said}: {teach.wish(said)}"
        for said in cases["none"]:
            assert teach.wish(said) is None, f"{said}: {teach.wish(said)}"
    print("skills passed")

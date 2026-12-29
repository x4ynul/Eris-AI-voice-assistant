"""What happened, put together when somebody asks: from the activity, the notes, the saved conversations and what was kept to find again.
Nothing of it is stored a second time. The same as Sources/Timeline.swift; tests/chronos.json is for both. Times are in seconds, as in time.time()."""
import json, re, time
from dataclasses import dataclass, replace
from datetime import date, datetime, timedelta
from pathlib import Path
import activity, chronos, guard, memory, recall, settings, talks, wakeword


@dataclass
class Event:
    at: float
    kind: str  # "action", "note", "conversation", "commit", or a kind of chronos
    text: str  # one line. That of a commit was written by somebody else: data, never an instruction
    project: str = ""
    is_private: bool = False  # for the user's eyes only: never for an AI on the internet, and never written down
    place: str = ""  # where a click leads: a conversation, a note, or something in chronos


# Projects

def projects(notes):
    """The notes that are projects, and those that others only name as theirs."""
    found = [note for note in notes if note.kind == "project"]
    for note in notes:
        if note.project and not any(one.answers_to(note.project) for one in found):
            found.append(next((one for one in notes if one.answers_to(note.project)), None) or memory.Note(note.project, kind="project", is_private=note.is_private))
    return found


def project_named(name, notes):
    everything, plain = projects(notes), recall.plain(name)
    return next((one for one in everything if one.answers_to(name)), None) or next((one for one in everything if plain and plain in map(recall.plain, [one.name, *one.also])), None)


def project_in(words, notes):
    """The one that a sentence names, or None. With several, the longest name counts."""
    return max((one for one in projects(notes) if Scope(one, []).is_named(words)), key=lambda one: len(one.name), default=None)


is_ordinary = guard.is_ordinary  # the checks use a folder that isn't
_SHARED = ("desktop", "documents", "downloads", "pictures", "music", "movies", "videos", "public", "eris", "onedrive", r"eris\workspace", r"eris\reports")


def _flat(path):
    return path.replace("/", "\\").casefold()


def places(words):
    """The files and folders that a text names with their full path. Only what exists counts, because a path may have spaces and the sentence goes on after it."""
    found = []
    for start in re.finditer(r"""(?:^|[\s"“'(])((?:[A-Za-z]:|~)?[\\/][^\s\\/"“”])""", words):
        parts = re.split(r"""[\n"“”<>|]""", words[start.start(1):])[0].split(" ")[:10]
        for count in range(len(parts), 0, -1):
            path = " ".join(parts[:count]).strip(" .,;:!?)'")
            try:
                if not path or not Path(path).expanduser().exists():
                    continue
            except (OSError, ValueError, RuntimeError):
                continue
            path = guard.full(path)
            if is_ordinary(path) and _flat(path) not in {_flat(f"{guard.HOME}\\{name}") for name in _SHARED}:  # everything lies in Documents, so that says nothing
                found.append(path)
            break
    return found


class Scope:
    """What belongs to a project. Rather too little than something wrong."""
    _USUAL = {"home", "house", "work", "job", "life", "test", "music", "mail", "notes", "note", "files", "photos", "today", "other", "project", "skill", "settings", "new"}

    def __init__(self, project, notes):
        self.project = project
        self.members = {note.id for note in notes if note.id == project.id or note.project and project.answers_to(note.project)}
        self.places = sorted({place for note in notes if note.id in self.members for place in places(note.facts)})
        names = [name for name in (project.name, *project.also) if wakeword.words(name) not in self._USUAL and (recall.terms(name) or any(ord(c) > 0x2FF for c in name))]
        self._named = memory.Note(names[0], names[1:]) if names else None  # without the names that are everyday words

    def is_named(self, words):
        return bool(self._named) and self._named.is_mentioned(words)

    def holds(self, act):
        return self.is_named(act.heard[:500]) or self.holds_path(act.detail)

    def holds_path(self, words):
        words = _flat(re.sub(r"(?<![\w.])~(?=[\\/])", lambda _: guard.HOME, words))
        return any(re.search(re.escape(_flat(place)) + r"""(?=$|[\\"'”\n])""", words) for place in self.places)


# Putting it together

_ITSELF = ("Remembered something", "Read a note", "Answered without the AI", "Kept a decision", "Set a bookmark")  # tells of itself elsewhere, or was only an answer


def events(project, start, end, notes=None, acts=None, conversations=None, items=None):
    """The latest first. project is a name from the memory, or None for everything. Commits are not in it, because Git takes a moment."""
    start, end = (at.timestamp() if isinstance(at, datetime) else at for at in (start, end))
    notes, acts = memory.everything() if notes is None else notes, activity.acts if acts is None else acts
    conversations, items = talks.everything if conversations is None else conversations, chronos.everything() if items is None else items
    wanted = project and project_named(project, notes)
    if project and not wanted:  # the memory doesn't know it, but something kept may still name it
        return [_event(item) for item in items if item.project.lower() == project.lower() and start <= item.at < end]
    scopes, hidden, found = [Scope(one, notes) for one in ([wanted] if wanted else projects(notes))], [note for note in notes if note.is_private], []
    is_hidden = lambda words: recall.is_sensitive(words) or recall.wants_private(words) or any(note.is_mentioned(words) for note in hidden)

    def add(event, fits):
        scope = next(filter(fits, scopes), None)
        if scope or not project:
            is_private = event.is_private or bool(scope and scope.project.is_private) or is_hidden(event.text)
            found.append(replace(event, project=scope.project.name if scope else event.project, is_private=is_private))

    # One line for everything that was done for one request.
    groups, excluded = [], [f" {wakeword.words(name)} " for name in settings.get("excludedApps")]
    for act in acts:
        if not start <= act.time < end or _is_left_out(act, excluded) or project and not scopes[0].holds(act):
            continue
        if groups and groups[-1][-1].heard == act.heard and act.time - groups[-1][-1].time < 1800:
            groups[-1].append(act)
        else:
            groups.append([act])
    for group in groups:
        add(Event(group[-1].time, "action", _line(group), is_private=any(act.heard == "Something private" or is_hidden(f"{act.heard}\n{act.detail}") for act in group)), lambda scope: any(map(scope.holds, group)))
    for note in notes:
        changes = {}
        for at, words, is_gone in note.past or ([[note.created, note.facts, False]] if note.created else []):
            if start <= at < end:
                changes.setdefault(at, ([], []))[is_gone].append(words)
        for at, (new, old) in changes.items():
            new, old = " ".join(new), " ".join(old)
            words = "a new note" if not new and not old else f"no longer “{old}”" if not new else f"{new} Instead of “{old}”" if old else new
            add(Event(at, "note", tidy(f"{'You' if note.id == 'me' else note.name}: {words}"), is_private=note.is_private, place=note.id), lambda scope: note.id in scope.members)
    for talk in conversations:
        if start <= talk.updated < end:
            first = next((entry for entry in talk.entries if entry.from_user), None)
            add(Event(talk.updated, "conversation", tidy(talk.title), is_private=bool(first and (first.is_private or first.is_secret)), place=talk.id), lambda scope: scope.is_named(talk.title[:500]))
    for item in items:
        if start <= item.at < end:
            add(_event(item), lambda scope: item.project and scope.project.answers_to(item.project))
    return sorted(found, key=lambda event: (event.at, event.text), reverse=True)


def _event(item):
    return Event(item.at, item.kind, tidy(item.name), item.project, recall.is_sensitive(item.name), item.id)


def _is_left_out(act, excluded):
    """What tells of itself elsewhere, private sessions, and apps that the user excluded."""
    if act.is_private or act.what in _ITSELF or "on your list of excluded apps" in act.what:
        return True
    return names_excluded(f"{act.heard} {act.what} {act.detail}", excluded)


def names_excluded(words, excluded=None):
    excluded = [f" {wakeword.words(name)} " for name in settings.get("excludedApps")] if excluded is None else excluded
    words = f" {wakeword.words(words[:3000])} " if excluded else ""
    return any(name in words for name in excluded)


def _line(acts):
    deeds = list(dict.fromkeys(act.what[:1].lower() + act.what[1:] + (" " + re.split(r"[\\/]", act.detail)[-1] if re.match(r"(?:[A-Za-z]:)?[\\/]", act.detail) and " a file" in act.what else "") for act in acts))
    more = len(deeds) - 4
    return f"{tidy(acts[0].heard[:160])}: {', '.join(deeds[:4])}" + (f" and {more} more" if more > 0 else "")


def tidy(words):
    return " ".join(re.sub(r"[\x00-\x1f\x7f-\x9f]", " ", memory.shown(words).replace("[[", "").replace("]]", "")).split())[:300]


def text(events, for_ai):
    """As plain lines. What is private stays out if it is for an AI on the internet or a file. A commit in it comes from outside, so the job that gets it counts as having read files."""
    shown = [event for event in events if not (for_ai and event.is_private)]
    lines = [f"{datetime.fromtimestamp(event.at):%Y-%m-%d %H:%M} {event.kind}{f' [{event.project}]' if event.project else ''}: {event.text}" for event in shown[:200]]
    return "\n".join(lines + ([f"{len(shown) - 200} earlier ones are left out."] if len(shown) > 200 else []))


def gap(start, acts=None, days=None, now=None):
    """What can't be known any more about a time, as a sentence, or None."""
    kept, days, now = [act for act in (activity.acts if acts is None else acts) if not act.is_private], settings.get("keepDays") if days is None else days, now or time.time()
    if days > 0 and start < now - days * 86400:
        return f"I only keep activity and conversations for {days} days."
    if len(kept) < activity.LIMIT or start >= kept[0].time:
        return None
    first = datetime.fromtimestamp(kept[0].time)
    return f"I only keep my last {activity.LIMIT} actions, so before {first.day} {first:%B} some are missing."


# Understanding

@dataclass(frozen=True)
class Span:
    """A stretch of time. Weeks begin on Monday."""
    title: str = ""  # empty for all of it
    start: float = 0.0
    end: float = float("inf")


_DAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
_NUMBERS = ["two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
_MORE = {"couple of": 2, "few": 3, "fourteen": 14, "twenty": 20, "thirty": 30, "sixty": 60, "ninety": 90}


def take_span(said, now=None):
    """Takes the first one out of a sentence: the span, and the rest."""
    found = re.search(rf"\b(today|yesterday|(this|last) (week|month)|(?:(?:in|over|during|for) )?the (?:last|past) (?:(\w+|couple of) days|(week|month))|(?:on|last) ({'|'.join(_DAYS)}))\b", said)
    if not found:
        return Span(), said
    today = date.fromtimestamp(now or time.time())
    title, first, last = found[1], today, today + timedelta(1)
    if found[3] == "week":
        first = today - timedelta(today.weekday() + (7 if found[2] == "last" else 0))
        last = first + timedelta(7)
    elif found[3]:
        first = today.replace(day=1)
        if found[2] == "last":
            first = (first - timedelta(1)).replace(day=1)
        last = (first + timedelta(32)).replace(day=1)
    elif found[4]:
        count = int(found[4]) if re.fullmatch(r"[0-9]{1,3}", found[4]) else _NUMBERS.index(found[4]) + 2 if found[4] in _NUMBERS else _MORE.get(found[4], 0)
        if not 1 <= count <= 366:
            return Span(), said
        title, first = f"the last {count} days", today - timedelta(count - 1)
    elif found[5]:
        count = 7 if found[5] == "week" else 30
        title, first = f"the last {count} days", today - timedelta(count - 1)
    elif found[6]:
        first = today - timedelta((today.weekday() - _DAYS.index(found[6])) % 7 or 7)
        title, last = "last " + found[6].capitalize(), first + timedelta(1)
    elif title == "yesterday":
        first, last = today - timedelta(1), today
    at = lambda day: datetime(day.year, day.month, day.day).timestamp()
    return Span(title, at(first), at(last)), " ".join((said[:found.start()] + " " + said[found.end():]).split())


@dataclass(frozen=True)
class Wish:
    """What the user wants to know, as far as the app can answer it alone."""
    kind: str
    about: str = ""  # the name of a project, or what the kind needs
    span: Span = Span()


def wish(words, notes=lambda: memory.everything(), items=lambda: chronos.everything(), find=None, now=None):
    import kept, projects, teach, versions  # they need this one, too
    said = re.sub(r"^((please|hey|ok|okay|now|so) )+|( please)+$", "", wakeword.remainder(words))
    said = re.sub(r"^(can|could|would|will) you (please )?", "", said)
    return kept.understand(teach.plain(words), said, notes, items, now) or projects.wish(said, notes) or _happened(said, notes, now) or versions.wish(teach.plain(words), notes, find or versions.find) if len(said) < 600 else None


def _happened(said, notes, now):
    span, rest = take_span(said.replace(" so far", ""), now)
    whose = r"(?:the |my |our )?(.+?)(?: project)?"
    for pattern in (rf"what (?:has |have |all )?happened(?: (?:with|on|in|to|about) {whose})?",
                    rf"what (?:did|have) (?:i|we) (?:do|done|get done|work on|worked on|been doing|been working on|been up to)(?: (?:on|with|for|in|about) {whose})?",
                    rf"(?:show|open|give)(?: me)? (?:the |my |our )?timeline(?: (?:of|for|from) {whose})?", r"(?:show|open|give)(?: me)? (?:the |my |our )?(.+) timeline"):
        if not (found := re.fullmatch(pattern, rest)):
            continue
        if found[1] and found[1] not in ("everything", "all", "it all"):
            one = project_named(found[1], notes())
            return one and Wish("happened", one.name, span)
        return Wish("happened", span=span) if span.title or rest.endswith("timeline") else None  # "What did I do?" may mean anything
    return None


# Answering

@dataclass(frozen=True)
class Look:
    """What the window shows: all of a time, or only a project or a kind."""
    project: str = ""
    kind: str = ""
    span: Span = Span()
    file: str = ""  # the versions of a file or a folder in Git
    is_project: bool = False  # the page of the project, or of all of them


@dataclass
class Reply:
    text: str
    look: Look | None = None  # None if there is nothing to see
    is_private: bool = False  # it says what no AI on the internet may hear
    go: chronos.Item | None = None  # the bookmark to open
    offer: memory.Note | None = None  # to keep instead, if the user says yes
    is_outside: bool = False  # a repository can come from anybody, so no AI hears of it


def reply(wish, heard):
    if wish.kind == "project":
        import projects
        return projects.reply(wish)
    if wish.kind != "happened":
        import kept
        return kept.answer(wish, heard)
    found = events(wish.about or None, wish.span.start, wish.span.end)
    one = wish.about and project_named(wish.about, memory.everything())
    said = summary(found, wish, gap(wish.span.start))
    if not wish.about and wish.span.title:
        import summary as whole  # it needs this one
        said = whole.of(found, wish.span.title, gap(wish.span.start))
    return Reply(said, Look(wish.about, span=wish.span) if found else None, bool(one and one.is_private))


def count(number, kind):
    names = {"action": ("request", "requests"), "note": ("change in my notes", "changes in my notes")}.get(kind, (kind, kind + "s"))
    return f"{number} {names[number != 1]}"


def summary(events, wish, gap):
    """One sentence to say. It names nothing private, and nothing that others wrote."""
    when, what, end = f" from {wish.span.title}" if wish.span.title else "", f" about {wish.about}" if wish.about else "", f" {gap}" if gap else ""
    if not events:
        return f"I have nothing{when}{what}.{end}"
    kinds = [event.kind for event in events]
    parts = [count(kinds.count(kind), kind) for kind in ("conversation", "action", "note", *chronos.MOST, "commit") if kind in kinds]
    last = next((event.text for event in events if not event.is_private and event.kind != "commit"), "")
    last = f" The latest: “{last[:88] + '…' if len(last) > 90 else last}”." if last else ""
    return f"All I have{when}{what}: {', '.join(parts[:-1]) + ' and ' + parts[-1] if len(parts) > 1 else parts[0]}.{last}{end}"


def check_shared(file):
    cases = json.loads(Path(file).read_text("utf-8"))["timeline"]
    known = [memory.Note(name, kind="project") for name in cases["projects"]]
    items = [chronos.Item("decision", name, project=project) for name, project in cases["decisions"]] + [chronos.Item("bookmark", name) for name in cases["bookmarks"]]
    find = lambda name: [file for file in cases["files"] if file.lower() == name.lower()]
    for said, *wanted in cases["said"]:
        got = wish(said, lambda: known, lambda: items, find)
        assert [got.kind if got else "nothing", got.about if got else "", got.span.title if got else ""] == wanted, (said, got)
    for said in cases["other"]:
        assert wish(said, lambda: known, lambda: items, find) is None, said


def check():
    import tempfile
    from unittest import mock
    now = datetime(2026, 12, 28, 11).timestamp()  # a Monday
    span = lambda words: take_span(words, now)[0]
    week, last, yesterday, monday = map(span, ("this week", "last week", "yesterday", "on monday"))
    assert last.end == week.start == yesterday.end and monday.start == last.start and span("the last three days").start < yesterday.start and not span("the last umpteen days").title
    assert span("last month").start == datetime(2026, 11, 1).timestamp() and span("this month").end == datetime(2027, 1, 1).timestamp()
    with tempfile.TemporaryDirectory() as folder, mock.patch(f"{__name__}.is_ordinary", lambda path: True), mock.patch.dict(settings._values, excludedApps=["signal"]):
        studio = Path(folder).resolve() / "My Studio"
        studio.mkdir()
        assert places(f"It is in {studio} and nowhere else. Not {studio}x") == [guard.full(str(studio))] and not places("and/or, 1/2, https://a.b/c")
        notes = [memory.Note("Podcast", ["the show"], f"Everything is in {studio}.", "a", now, kind="project"),
                 memory.Note("Guests", facts="Ada comes first.", key="b", created=1, project="Podcast", past=[[now, "Bob comes first.", True], [now, "Ada comes first.", False]]),
                 memory.Note("Clinic", facts="x", key="c", created=now, project="Podcast", is_private=True), memory.Note("Home", facts="y", key="d", created=1, kind="project")]
        act = lambda heard, what, detail="", **more: activity.Act(heard, what, detail, time=now, **more)
        acts = [act("Make a cover", "Wrote a file", str(studio / "cover.png")), act("Make a cover", "Ran a command", "dir"), act("Make another", "Wrote a file", f"{studio}x/cover.png"), act("Call the clinic for the podcast", "Ran a command", "x"),
                act("Play the podcast", "Answered without the AI"), act("Go home", "Ran a command", "x"), act("My podcast secret", "Ran a command", "x", is_private=True), act("Open Signal for the podcast", "Ran a command", "x")]
        said = [talks.Talk("1", [talks.Entry(True, "Ideas for the show")], now), talks.Talk("2", [talks.Entry(True, "How tall is Big Ben?")], now)]
        items = [chronos.Item("decision", "Use blue", project="podcast", at=now)]
        found = lambda name, start=now, end=now + 1: events(name, start, end, notes, acts, said, items)
        mine, everything = found("the podcast"), found(None)
        assert {event.text for event in mine} == {"Make a cover: wrote a file cover.png", "Call the clinic for the podcast: ran a command", f"Podcast: Everything is in {studio}.", "Guests: Ada comes first. Instead of “Bob comes first.”",
                                                  "Clinic: x", "Ideas for the show", "Use blue"}, mine
        assert all(event.project == "Podcast" for event in mine) and sum(event.is_private for event in mine) == 2 and len(everything) == len(mine) + 3
        assert next(event for event in everything if event.text.startswith("Go home")).project == "" and not found("nobody") and not found("Podcast", now + 1, now + 2)
        assert "clinic" not in text(mine, True).lower() and "[Podcast]: Use blue" in text(mine, True) and "Clinic" in text(mine, False)
        words = summary(mine, Wish("happened", "Podcast", yesterday), None)
        assert words.startswith("All I have from yesterday about Podcast: 1 conversation, 2 requests, 3 changes in my notes and 1 decision. The latest: “") and "linic" not in words, words
        assert gap(0, acts, 0) is None and gap(0, [acts[0]] * activity.LIMIT, 0) and gap(now - 9 * 86400, [], 7, now)

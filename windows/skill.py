"""Something Eris has learned to do: steps in a fixed form, kept as JSON. The same as in Sources/Skill.swift.

A skill can only ask for what Eris can do anyway. Nothing in it can give a permission: whether a step may happen is decided by guard.py,
each time, and by what the user has seen and approved."""
import json, os, re, sys, unicodedata
from dataclasses import dataclass, field, replace
from datetime import datetime, timedelta
import guard, memory, quick

FORMAT = "eris-skill"
MOST_STEPS, MOST_ITEMS, MOST_ACTIONS, DEEPEST = 40, 200, 500, 5
ACTS = {"do": "Everyday command", "say": "Say", "run": "Command line", "ai": "Ask the AI", "ask": "Ask me first", "use": "Another skill", "move": "Move files", "copy": "Copy files",
        "wait": "Wait (seconds)"}
TESTS = ("exists", "runs", "between", "days", "contains")
DAYS = "Monday Tuesday Wednesday Thursday Friday Saturday Sunday".split()
_TAKEN = {"last", "item", "file", "files", "today", "time"}
_TIME = re.compile(r"([01][0-9]|2[0-3]):[0-5][0-9]")
_HOLE = re.compile(r"\{\{\s*([\w\-]+)\s*\}\}")


class Problem(Exception):
    """What is wrong with a skill, in words for the user."""


@dataclass
class Condition:
    """One thing that is so or isn't. Nothing here can be a command."""
    test: str
    first: str
    second: str = ""
    is_not: bool = False

    @property
    def words(self):
        text = {"exists": f"“{self.first}” exists", "runs": f"{self.first} is open", "between": f"it's between {self.first} and {self.second}",
                "contains": f"“{self.first}” contains “{self.second}”"}.get(self.test) or f"it's {day_words([int(d) for d in self.first.split(',')])}"
        return ("not: " if self.is_not else "") + text

    def holds(self, fill, now=None):
        """fill puts the values in."""
        now = now or datetime.now()
        if self.test == "exists":
            is_so = os.path.exists(where(fill(self.first)))
        elif self.test == "runs":
            is_so = bool(quick.programs(fill(self.first)) & running())
        elif self.test == "between":
            time = f"{now:%H:%M}"
            is_so = self.first <= time < self.second if self.first <= self.second else time >= self.first or time < self.second  # over midnight
        elif self.test == "days":
            is_so = str(now.isoweekday()) in self.first.split(",")
        else:
            is_so = _folded(fill(self.second)) in _folded(fill(self.first))
        return is_so != self.is_not

    @property
    def json(self):
        value = [self.first, self.second] if self.test in ("between", "contains") else [int(d) for d in self.first.split(",")] if self.test == "days" else self.first
        return {self.test: value, **({"not": True} if self.is_not else {})}


@dataclass
class Step:
    act: str
    text: str
    to: str = ""  # for files
    values: dict = field(default_factory=dict)  # "with", for another skill
    id: str = ""
    needs: list | None = None  # without it, a step waits for the one before
    priority: int = 0
    only: Condition | None = None  # "if"
    each: str = ""
    timeout: int | None = None
    retries: int = 0
    check: Condition | None = None  # whether it worked
    otherwise: str = "stop"  # or "go on", "undo"
    undo: list = field(default_factory=list)

    @property
    def placeholders(self):
        return [name for text in (self.text, self.to, *self.values.values()) for name in placeholders(text)]

    @property
    def more(self):
        """All that it says besides what it does."""
        return "; ".join(filter(None, [
            self.only and f"only if {self.only.words}", self.each and f"for each of {self.each}", self.needs and f"after {', '.join(self.needs)}",
            self.retries and f"tries {self.retries + 1} times", self.check and f"worked if {self.check.words}",
            {"undo": "if it fails, the steps before are undone", "go on": "if it fails, goes on"}.get(self.otherwise),
            self.undo and "undone by: " + "; ".join(step.words for step in self.undo)]))

    @property
    def words(self):
        given = f" with {', '.join(f'{key}: {value}' for key, value in sorted(self.values.items()))}" if self.values else ""
        what = {"do": capital(self.text), "say": f"Say “{self.text}”", "run": f"Run: {self.text}", "ai": f"Ask the AI: {self.text}", "ask": f"Ask you: {self.text}",
                "use": f"Use the skill “{self.text}”{given}", "move": f"Move {self.text} to {self.to}", "copy": f"Copy {self.text} to {self.to}"}.get(self.act) or f"Wait {quick.spoken(int(self.text))}"
        return what + (f" ({self.more})" if self.more else "")

    @property
    def json(self):
        extra = {"to": self.to, "with": self.values, "id": self.id, "priority": self.priority, "if": self.only and self.only.json, "each": self.each, "timeout": self.timeout, "retries": self.retries,
                 "check": self.check and self.check.json, "otherwise": "" if self.otherwise == "stop" else self.otherwise, "undo": [step.json for step in self.undo]}
        return {self.act: int(self.text) if self.act == "wait" and re.fullmatch("[0-9]+", self.text) else self.text, **({} if self.needs is None else {"needs": self.needs}), **{key: value for key, value in extra.items() if value}}


@dataclass
class Input:
    name: str
    question: str = ""
    value: str | None = None


@dataclass
class Schedule:
    time: str = ""
    days: list = field(default_factory=list)  # 1 is Monday
    date: str = ""
    every: int = 0  # minutes, instead of a time

    @property
    def words(self):
        if self.every:
            return "every " + quick.spoken(self.every * 60)
        if self.date:
            day = memory.day(self.date)
            return f"on {f'{day.day} {day:%B %Y}' if day else self.date} at {self.time}"
        which = "every day" if len(self.days) in (0, 7) else {(1, 2, 3, 4, 5): "every weekday", (6, 7): "at weekends"}.get(tuple(self.days)) or "every " + day_words(self.days)
        return f"{which} at {self.time}"

    def next(self, after, last):
        """The first time after that one, or None if there is none any more. last is when it ran last."""
        if self.every:
            wait = timedelta(minutes=self.every)
            return last + (max(timedelta(0), after - last) // wait + 1) * wait
        hour, minute = map(int, self.time.split(":"))
        if self.date:
            day = memory.day(self.date)
            at = day and datetime(day.year, day.month, day.day, hour, minute)
            return at if at and at > after else None
        at = after.replace(hour=hour, minute=minute, second=0, microsecond=0)
        while at <= after or self.days and at.isoweekday() not in self.days:
            at += timedelta(days=1)
        return at


@dataclass
class Event:
    kind: str  # "file", "opens" or "quits"
    place: str
    ending: str = ""

    @property
    def words(self):
        return f"when a new {self.ending.upper() + ' ' if self.ending else ''}file lands in {self.place}" if self.kind == "file" else f"when {self.place} {self.kind}"


@dataclass
class Skill:
    name: str
    steps: list
    id: str = ""
    about: str = ""
    phrases: list = field(default_factory=list)
    inputs: list = field(default_factory=list)
    schedule: Schedule | None = None
    event: Event | None = None

    def __post_init__(self):
        self.id = self.id or id_for(self.name)

    @property
    def problem(self):
        """What makes no sense as a whole."""
        import forge, teach
        if not self.name.strip() or not self.id:
            return "The skill needs a name."
        if not self.steps:
            return "The skill needs at least one step."
        if len(self.steps) > MOST_STEPS:
            return f"A skill can have {MOST_STEPS} steps at most."
        names = [one.name for one in self.inputs]
        ids = [step.id for step in self.steps if step.id]
        if len({*ids, *names}) != len(ids) + len(names):
            return "Two steps or things to fill in have the same name."
        for i, step in enumerate(self.steps, 1):
            if not step.text.strip():
                return f"Step {i} is empty."
            if step.act == "wait" and not (re.fullmatch("[0-9]{1,4}", step.text) and 1 <= int(step.text) <= 3600):
                return f"Step {i} can wait for 1 to 3600 seconds."
            if step.act in ("move", "copy") and not step.to:
                return f"Step {i} needs a folder to put the files in."
            before = {one.id for one in self.steps[:i - 1] if one.id}  # only steps further up, so it can never go round in circles
            if unknown := next((one for one in step.needs or [] if one not in before), None):
                return f"Step {i} needs “{unknown}”, which isn't a step before it."
            known = before | {*names, "today", "time", "last"} | ({"item"} if step.each else set()) | ({"file", "files"} if self.event and self.event.kind == "file" else set())
            used = [*step.placeholders, *(name for one in (step.only, step.check) if one for name in placeholders(one.first + one.second)), *placeholders(step.each),
                    *(name for one in step.undo for name in one.placeholders)]
            if unknown := next((name for name in used if name not in known), None):
                return f"Step {i} uses {{{{{unknown}}}}}, which nothing fills in."
            for one in (step, *step.undo):
                if one.act == "do" and not placeholders(one.text) and not forge.knows(one.text):
                    return f"Step {i}: “{one.text}” isn't an everyday command."
        if self.schedule and self.schedule.date and not self.schedule.next(datetime.now(), datetime.now()):
            return "The time of the schedule is over already."
        for phrase in self.phrases:
            if problem := teach.problem(phrase):
                return problem
            if unknown := next((name for name in placeholders(phrase) if name not in names), None):
                return f"The phrase uses {{{{{unknown}}}}}, which nothing fills in."
        return None

    @property
    def json(self):
        extra = {"description": self.about, "phrases": self.phrases,
                 "inputs": [{"name": one.name, **({"question": one.question} if one.question else {}), **({} if one.value is None else {"value": one.value})} for one in self.inputs],
                 "schedule": self.schedule and ({"every": self.schedule.every} if self.schedule.every else
                                                {"time": self.schedule.time, **({"days": self.schedule.days} if self.schedule.days else {}), **({"date": self.schedule.date} if self.schedule.date else {})}),
                 "event": self.event and {self.event.kind: self.event.place, **({"ending": self.event.ending} if self.event.ending else {})}}
        return {"format": FORMAT, "version": 1, "id": self.id, "name": self.name, "steps": [step.json for step in self.steps], **{key: value for key, value in extra.items() if value}}

    @property
    def body(self):
        """Always the same text for the same skill, so that what was approved can be compared."""
        return json.dumps(self.json, sort_keys=True, ensure_ascii=False, separators=(",", ":"))

    @property
    def file(self):
        return json.dumps(self.json, sort_keys=True, ensure_ascii=False, indent=2)

    @property
    def starts(self):
        return [*(f"when you say “{phrase}”" for phrase in self.phrases), *(one.words for one in (self.schedule, self.event) if one)]

    @property
    def words(self):
        """All of it, for the user to approve."""
        import forge
        lines = [f"Starts {', or '.join(self.starts)}."] if self.starts else []
        lines += [f"Asks you for {{{{{one.name}}}}}." if one.value is None else f"Fills in {{{{{one.name}}}}} with “{one.value}”, unless you say something else." for one in self.inputs]
        for i, step in enumerate(self.steps, 1):
            need = forge.need(step, self)
            lines.append(f"{i}. {step.words}" + (f" [{need}]" if need else ""))
        return "\n".join(lines)


# Small things

def placeholders(text):
    return _HOLE.findall(text)


def fill(text, value, is_command=False):
    """Puts the values in. In a command line each one is quoted, so it can't become a command."""
    def put(hole):
        given = value(hole[1]) or ""
        return "'" + re.sub("(['\u2018-\u201b])", r"\1\1", given) + "'" if is_command else given  # PowerShell ends a text at curly quotes too
    return _HOLE.sub(put, text)


def capital(text):
    return text[:1].upper() + text[1:]


def id_for(name):
    return re.sub(r"[\W_]+", "-", _folded(name))[:60].strip("-")


def _folded(text):
    return "".join(c for c in unicodedata.normalize("NFKD", text).casefold() if not unicodedata.combining(c))


def day_words(days):
    return {(1, 2, 3, 4, 5): "a weekday", (6, 7): "the weekend"}.get(tuple(days)) or ", ".join(DAYS[day - 1] for day in days)


def where(path):
    """A place on this PC."""
    return guard.full(path) if sys.platform == "win32" else os.path.expanduser(path)


def running():
    if sys.platform != "win32":
        return set()
    import win
    return win.programs()


# Reading

def read(data, is_kept=False):
    """is_kept if it was checked before it was saved. An app may be gone since, which only stops the step that opens it."""
    try:
        found = data if isinstance(data, dict) else json.loads(data) if len(data) < 200_000 else None
    except (ValueError, RecursionError):
        found = None
    if not isinstance(found, dict):
        raise Problem("That isn't a skill.")
    skill = _skill(_Box(found, "the skill"))
    if not is_kept and (problem := skill.problem):
        raise Problem(problem)
    return skill


class _Box:
    """Reads the parts of a skill, and says in plain words what is wrong with them. Strict on purpose: a word that isn't known could be
    a condition with a typing mistake, and leaving it out would change what the skill does."""
    def __init__(self, json, name):
        self.json, self.name = {key: value for key, value in json.items() if value is not None}, name  # an AI writes null for what it leaves out

    def wrong(self, key):
        return Problem(f"“{key}” in {self.name} isn't right.")

    def only(self, *keys):
        if other := next((key for key in sorted(self.json) if key not in keys), None):
            raise Problem(f"I don't know what “{other[:40]}” means in {self.name}.")

    def one_of(self, keys, problem):
        found = [key for key in keys if key in self.json]
        if len(found) != 1:
            raise Problem(problem)
        return found[0]

    def _clean(self, text, key):
        """Signs nobody can see could hide what a step does from the one who approves it."""
        if memory.shown(text) != text or any(unicodedata.category(c) in ("Cc", "Cs") and c not in "\n\t" for c in text):
            raise Problem(f"“{key}” in {self.name} holds hidden signs.")
        return text

    def text(self, key, most, needed=False):
        if key not in self.json:
            if needed:
                raise Problem(f"“{key}” is missing in {self.name}.")
            return ""
        text = self.json[key]
        if not isinstance(text, str) or len(text) > most or needed and not text.strip():
            raise self.wrong(key)
        return self._clean(text, key)

    def texts(self, key, count, most):
        found = self.json.get(key, [])
        found = [found] if isinstance(found, str) else found
        if not isinstance(found, list) or len(found) > count or not all(isinstance(one, str) and 0 < len(one) <= most for one in found):
            raise self.wrong(key)
        return [self._clean(one, key) for one in found]

    @staticmethod
    def _is_whole(value, low, high):
        return type(value) in (int, float) and low <= value <= high and value == int(value)

    def number(self, key, low, high):
        if key not in self.json:
            return None
        if not self._is_whole(self.json[key], low, high):
            raise self.wrong(key)
        return int(self.json[key])

    def numbers(self, key, low, high):
        if key not in self.json:
            return []
        found = self.json[key]
        if not isinstance(found, list) or not found or not all(self._is_whole(one, low, high) for one in found):
            raise self.wrong(key)
        return sorted({int(one) for one in found})

    def flag(self, key):
        if not isinstance(self.json.get(key, False), bool):
            raise self.wrong(key)
        return self.json.get(key, False)

    def box(self, key):
        if key not in self.json:
            return None
        if not isinstance(self.json[key], dict):
            raise self.wrong(key)
        return _Box(self.json[key], f"“{key}” of {self.name}")

    def boxes(self, key, count):
        found = self.json.get(key, [])
        if not isinstance(found, list) or len(found) > count or not all(isinstance(one, dict) for one in found):
            raise self.wrong(key)
        return [_Box(one, f"step {i}" if key == "steps" else f"“{key}” of {self.name}") for i, one in enumerate(found, 1)]


def _skill(box):
    box.only("format", "version", "id", "name", "description", "phrases", "inputs", "schedule", "event", "steps")
    if box.json.get("format", FORMAT) != FORMAT:
        raise Problem("That isn't a skill from Eris.")
    if box.json.get("version", 1) != 1 or isinstance(box.json.get("version"), bool):
        raise Problem("That skill is from a newer version of Eris. Update first.")
    name, about = box.text("name", 60, needed=True), box.text("description", 400)
    id = id_for(box.text("id", 60)) or id_for(name)
    if not id:
        raise Problem("The skill needs a name.")
    phrases, inputs = box.texts("phrases", 10, 80), []
    for one in box.boxes("inputs", 8):
        one.only("name", "question", "value")
        called = one.text("name", 30, needed=True)
        if not re.fullmatch(r"[A-Za-z]\w*", called) or called in _TAKEN:
            raise Problem(f"“{called}” can't be the name of something to fill in.")
        inputs.append(Input(called, one.text("question", 200), one.text("value", 400) if "value" in one.json else None))
    schedule = event = None
    if one := box.box("schedule"):
        one.only("time", "days", "date", "every")
        schedule = Schedule(one.text("time", 5), one.numbers("days", 1, 7), one.text("date", 10), one.number("every", 5, 10080) or 0)
        if (schedule.time or schedule.days or schedule.date) if schedule.every else not _TIME.fullmatch(schedule.time):
            raise Problem("The schedule needs a time such as 08:00, or how many minutes to wait each time, at least 5.")
        if schedule.date and (schedule.days or not memory.day(schedule.date)):
            raise Problem("The date of the schedule has to look like 2027-03-01.")
    if one := box.box("event"):
        one.only("file", "ending", "opens", "quits")
        kind = one.one_of(("file", "opens", "quits"), "An event is one of: a file, an app that opens, an app that quits.")
        event = Event(kind, one.text(kind, 300, needed=True), one.text("ending", 10).lower().replace(".", ""))
    return Skill(name, [_step(one) for one in box.boxes("steps", MOST_STEPS)], id, about, phrases, inputs, schedule, event)


def _step(box, is_undo=False):
    act = box.one_of(ACTS, f"{box.name} has to do exactly one thing.")
    box.only(act, "timeout", *(["to"] if act in ("move", "copy") else ["with"] if act == "use" else []),
             *([] if is_undo else ["id", "needs", "priority", "if", "each", "retries", "check", "otherwise", "undo"]))
    step = Step(act, str(box.number("wait", 1, 3600)) if act == "wait" else box.text(act, 4000, needed=True), box.text("to", 400, needed=act in ("move", "copy")), timeout=box.number("timeout", 1, 3600))
    if given := box.box("with"):
        step.values = {key: given.text(key, 400) for key in given.json}
    if is_undo:
        if act not in ("do", "run", "move") or "last" in step.placeholders:
            raise Problem(f"{box.name}: undoing can be an everyday command, a command line or moving a file.")
        return step
    step.id = box.text("id", 30)
    if step.id and (not re.fullmatch(r"[A-Za-z][\w\-]*", step.id) or step.id in _TAKEN):
        raise Problem(f"“{step.id}” can't be the name of a step.")
    step.needs = box.texts("needs", MOST_STEPS, 30) if "needs" in box.json else None
    step.priority, step.each, step.retries = box.number("priority", 0, 9) or 0, box.text("each", 1000), box.number("retries", 0, 3) or 0
    step.only, step.check = (one and _condition(one) for one in (box.box("if"), box.box("check")))
    step.otherwise = box.text("otherwise", 10) if "otherwise" in box.json else "stop"
    if step.otherwise not in ("stop", "go on", "undo"):
        raise Problem(f"{box.name}: “otherwise” is “stop”, “go on” or “undo”.")
    step.undo = [_step(one, is_undo=True) for one in box.boxes("undo", 5)]
    return step


def _condition(box):
    box.only(*TESTS, "not")
    test = box.one_of(TESTS, f"{box.name} has to test exactly one thing.")
    first = second = ""
    if test in ("exists", "runs"):
        first = box.text(test, 400, needed=True)
    elif test == "days":
        first = ",".join(map(str, box.numbers("days", 1, 7)))
    else:
        both = box.texts(test, 2, 5 if test == "between" else 400)
        if len(both) != 2 or test == "between" and not all(map(_TIME.fullmatch, both)):
            raise Problem(f"{box.name}: “between” takes two times such as 18:00." if test == "between" else f"{box.name}: “contains” takes a text and what to look for in it.")
        first, second = both
    return Condition(test, first, second, box.flag("not"))


def check():
    """Times and conditions. What a skill may look like is checked with tests/skills.json."""
    at = lambda day, hour, minute=0: datetime(2027, 3, day, hour, minute)  # 1 March 2027 is a Monday
    work, once, often = Schedule("08:00", [1, 2, 3, 4, 5]), Schedule("10:30", date="2027-03-03"), Schedule(every=30)
    assert work.next(at(5, 9), at(5, 9)) == at(8, 8) and work.next(at(1, 7), at(1, 7)) == at(1, 8) and work.next(at(1, 8), at(1, 8)) == at(2, 8)
    assert once.next(at(1, 0), at(1, 0)) == at(3, 10, 30) and once.next(at(4, 0), at(1, 0)) is None and often.next(at(1, 8, 10), at(1, 8)) == at(1, 8, 30)
    assert (work.words, once.words, often.words) == ("every weekday at 08:00", "on 3 March 2027 at 10:30", "every 30 minutes")
    same = lambda text: text
    night = Condition("between", "22:00", "06:00")
    assert night.holds(same, at(1, 23)) and not night.holds(same, at(1, 12)) and Condition("days", "1,3").holds(same, at(3, 1)) and Condition("days", "1", is_not=True).holds(same, at(2, 1))
    assert Condition("contains", "Crème brûlée", "BRULEE").holds(same) and not Condition("contains", "a", "b").holds(same)
    assert fill("echo {{a}} {{ b }}", {"a": "it's; rm x", "b": "’"}.get, True) == "echo 'it''s; rm x' '’’'" and fill("{{a}}", {"a": "$(b)"}.get) == "$(b)"
    assert id_for("Movie Time!") == "movie-time" and id_for("Café 東京") == "cafe-東京"

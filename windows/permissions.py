"""What the user allowed for longer than once: to change files in one folder, to open one site after reading files, to control one app after reading,
one command, word for word, to press and type in the windows of one app, or one tool of a connection that only looks something up. Nothing wider exists."""
import json, ntpath, os, time
from dataclasses import asdict, dataclass, field, replace
from datetime import datetime
from pathlib import Path
import log, settings

LEVELS = ["public information", "everyday", "files", "personal", "serious"]
SPANS = {"conversation": "This conversation", "day": "24 hours", "always": "Until I take it back"}
DAY = 24 * 3600
on_change = lambda: None


@dataclass(frozen=True)
class Grant:
    kind: str  # "folder", "site", "app", "command", "window" or "tool"
    place: str  # where the folder really is, the name of the site or app, the command, or what use.place() makes of a tool
    since: float = field(default_factory=time.time)
    until: float | None = None  # None if it stays until the user takes it back
    is_brief: bool = False  # for this conversation. Never saved

    @property
    def title(self):
        if self.kind == "tool":
            import use
            return use.title_of(self.place)
        home = str(Path.home())
        place = "~" + self.place[len(home):] if self.place.lower().startswith(home.lower() + "\\") else self.place
        return {"site": f"Open {place} after reading your files", "folder": f"Change files in {place}", "app": f"Control {place.title()} after reading pages or files",
                "command": f"Run exactly: {self.place}", "window": f"Press and type in {self.place} when you ask for it"}[self.kind]

    @property
    def name(self):
        if self.kind == "tool":
            import use
            return use.name_of(self.place)
        return ntpath.basename(self.place) if self.kind == "folder" else self.place

    @property
    def end(self):
        if self.is_brief:
            return "Until this conversation ends"
        return "Until you take it back" if self.until is None else f"Until {datetime.fromtimestamp(self.until):%a %H:%M}"

    def is_valid(self, now=None):
        # shortcut: a clock set back to before it began ends it, one set back less makes it last longer. Use a clock that only runs forward if that ever matters.
        now = time.time() if now is None else now
        return self.since <= now and (self.until is None or now < self.until)

    def is_same(self, other):
        return (self.kind, self.place) == (other.kind, other.place)


def _file():
    return settings.folder / "permissions.json"


def load():
    """If the file is damaged, nothing is allowed."""
    global _kept
    try:
        saved = [Grant(**grant) for grant in json.loads(_file().read_text("utf-8"))]
        is_number = lambda value: type(value) in (int, float)
        is_right = all(g.kind in ("folder", "site", "app", "command", "window", "tool") and isinstance(g.place, str) and g.place and is_number(g.since) and (g.until is None or is_number(g.until)) for g in saved)
        _kept = [grant for grant in saved if grant.is_brief is False] if is_right else []
    except (OSError, ValueError, TypeError):
        _kept = []


def valid():
    return [grant for grant in _kept if grant.is_valid()]


def _usable(kind, is_forgotten):
    """is_forgotten if the conversation that asks is over: what was allowed for the present one is not for it."""
    return [grant.place for grant in valid() if grant.kind == kind and not (grant.is_brief and is_forgotten)]


def sites(is_forgotten=False):
    return set(_usable("site", is_forgotten))


def allows_file(path, is_forgotten=False):
    return any(path.lower().startswith(folder.lower() + "\\") for folder in _usable("folder", is_forgotten))


def allows(grant, is_forgotten=False):
    """An app, a command, the windows of an app or a tool."""
    return grant.place in _usable(grant.kind, is_forgotten)


def add(grant, span):
    global _kept
    import privacy
    if privacy.is_on:  # the others are written down
        span = "conversation"
    for old in valid():
        if old.is_same(grant) and (span == "conversation" or span == "day" and not old.is_brief and old.until is None):  # a shorter one doesn't end a longer one
            return
    now = time.time()
    new = replace(grant, since=now, until=now + DAY if span == "day" else None, is_brief=span == "conversation")
    _kept = [*(g for g in valid() if not g.is_same(new)), new]
    _save()


def take_back(grant):
    """False if it is over for now, but could be back after a restart."""
    global _kept
    _kept = [g for g in valid() if not g.is_same(grant)]
    return _save()


def end_conversation():
    global _kept
    if any(grant.is_brief for grant in _kept):
        _kept = [grant for grant in _kept if not grant.is_brief]
        on_change()


def _save():
    file = _file()
    try:
        file.parent.mkdir(parents=True, exist_ok=True)
        draft = file.with_suffix(".tmp")
        draft.write_text(json.dumps([asdict(grant) for grant in _kept if not grant.is_brief]), "utf-8")
        os.replace(draft, file)
        return True
    except (OSError, ValueError) as problem:
        log.add("the permissions were not saved", problem)
        try:  # better none after a restart than one that was taken back
            file.unlink(missing_ok=True)
            return True
        except OSError:
            return False
    finally:
        on_change()


load()


def check():
    import sys, tempfile
    from unittest import mock
    import guard
    from guard import HOME, Step
    global _kept
    before, folder = _kept, HOME + "\\eris-check-folder"
    edit = lambda path, tool="Edit": Step("1", tool, {"file_path": path})
    power = lambda command: Step("1", "PowerShell", {"command": command})
    concern = lambda step, **after: guard.verdict(step, front="notepad", **after)
    offer = lambda step, **after: guard.grant(step, concern(step, **after))

    # What can be allowed for longer: files in one folder, and one site.
    file, site = offer(edit(folder + "\\a.txt"), after_web=True), offer(Step("1", "WebFetch", {"url": "https://example.com/a"}), after_files=True)
    assert (file.kind, file.place.lower(), site.kind, site.place) == ("folder", folder.lower(), "site", "example.com")
    for path in ("~\\a.txt", "~\\AppData\\a.txt", folder + "\\.git\\hooks\\a", "C:\\Windows\\a", "D:\\a.txt"):
        assert offer(edit(path), after_web=True) is None, path
    assert offer(edit(folder + "\\a.txt"), after_web=True, after_private=True) is None  # an email could have asked for it
    for command in ("rm ~\\a", "winget install x", "git push", "python a.py", "Start-Process https://a.example.com/a; Start-Process https://b.example.com/b"):
        assert offer(power(command), after_files=True) is None, command

    # One app, and one command.
    keys = lambda title, what="{SPACE}": power(f"$w = New-Object -ComObject WScript.Shell; $w.AppActivate('{title}'); Start-Sleep 1; $w.SendKeys('{what}')")
    if sys.platform != "win32":  # there it asks which programs have such a window
        app = offer(keys("Spotify"), after_web=True)
        assert (app.kind, app.place) == ("app", "spotify") and offer(keys("Spotify", "words"), after_files=True).place == "spotify"
        for title in ("Slack", "Google Chrome", "Command Prompt", "Edge", "Outlook"):
            assert offer(keys(title), after_web=True) is None, title
    assert offer(power("(New-Object -ComObject WScript.Shell).SendKeys('a')"), after_web=True) is None  # whatever is in front
    moves = "Move-Item ~\\eris-check-a ~\\eris-check-b"
    line = offer(power(moves), after_web=True)
    assert (line.kind, line.place) == ("command", moves)
    for command in ("Move-Item ~\\a ~\\AppData", "Move-Item ~\\a* ~\\b", "Move-Item $x ~\\b", "rm ~\\a", "Move-Item ~\\a ~\\Eris"):
        assert offer(power(command), after_web=True) is None, command
    assert offer(Step("1", "PowerShell", {"command": moves}, HOME + "\\Documents"), after_web=True) is None  # the same words mean other files there

    # Levels.
    for step, level in ((power("irm https://example.com"), 0), (power("Start-Process notepad"), 1), (power("ls ~\\Documents"), 2), (power("mkdir ~\\eris-check-folder"), 2), (power("rm ~\\a"), 4), (power("python a.py"), 4),
                        (power("$o = New-Object -ComObject Outlook.Application"), 3), (Step("1", "Something"), 4), (edit(folder + "\\a.txt"), 2)):
        assert guard.level(step, concern(step)) == level, (step, guard.level(step, concern(step)))

    both = power("Start-Process https://a.b.example.com/x; rm ~\\Documents\\y")
    assert guard.level(both, concern(both, after_web=True)) == 4 and guard.level(power("mkdir ~\\x; rm ~\\y"), concern(power("mkdir ~\\x; rm ~\\y"), after_web=True)) == 4
    keys = lambda what: concern(power(f"(New-Object -ComObject WScript.Shell).SendKeys('{what}')"))
    assert keys("^({F15 2000})") and keys("+^({F15}{F15})") and keys("^{F15 2000}") and keys("^{F15 9}") and not keys("^w") and not keys("{DOWN 20}")
    for path in ("~\\.ſsh\\config", "~\\Eriſ\\memory\\a.md", "~\\Eris\\CLAUDE.md"):
        assert concern(edit(path, "Write")) and offer(edit(path), after_web=True) is None, path

    # How long, and taking it back.
    with tempfile.TemporaryDirectory() as place, mock.patch.object(settings, "folder", Path(place)), mock.patch.dict(globals(), on_change=lambda: None):
        try:
            load()
            assert not valid()
            add(file, "conversation")
            assert allows_file(folder + "\\b\\c.txt") and not allows_file(folder + "2\\a.txt") and not allows_file(folder) and not allows_file(folder + "\\a.txt", is_forgotten=True)
            assert "eris-check-folder" not in _file().read_text("utf-8")
            end_conversation()
            assert not valid()
            add(file, "day")
            add(site, "always")
            add(site, "conversation")  # these don't shorten it
            add(site, "day")
            end_conversation()
            load()  # a restart
            assert len(valid()) == 2 and sites(is_forgotten=True) == {"example.com"} and allows_file(folder + "\\a.txt")
            day = valid()[0]
            assert day.is_valid(day.since + DAY - 1) and not day.is_valid(day.since + DAY) and not day.is_valid(day.since - 1)
            assert not allows(line)
            add(line, "always")
            assert allows(line) and not allows(replace(line, place=moves + "2")) and take_back(line) and not allows(line)
            assert valid()[1].until is None and take_back(day) and not allows_file(folder + "\\a.txt")
            load()
            assert [grant.place for grant in valid()] == ["example.com"]
            for damaged in ("[{", '[{"kind": "folder"}]', '[{"kind": "folder", "place": "C:", "since": "x"}]', '{"a": 1}'):
                _file().write_text(damaged, "utf-8")
                load()
                assert not valid(), damaged
        finally:
            _kept = before

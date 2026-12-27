"""What the assistant did, kept on this PC so the user can look it up later, and what to paste into a bug report."""
import json, os, platform, sys, threading, time, uuid
from dataclasses import asdict, dataclass, field
from pathlib import Path
import files, settings

LIMIT = 300


@dataclass
class Act:
    heard: str  # the request behind it
    what: str
    detail: str = ""
    is_held: bool = False  # it was stopped, or waited for the user
    time: float = field(default_factory=time.time)
    id: str = field(default_factory=lambda: uuid.uuid4().hex)


def _file():
    return settings.folder / "activity.json"


def _load():
    try:
        saved = [Act(**act) for act in json.loads(_file().read_text("utf-8"))]
        return [act for act in saved if isinstance(act.time, (int, float)) and all(isinstance(text, str) for text in (act.heard, act.what, act.detail, act.id))]
    except FileNotFoundError:
        return []
    except (OSError, ValueError, TypeError):
        try:
            os.replace(_file(), _file().with_suffix(".damaged"))  # keep it, because the next action replaces the file
        except OSError:
            pass
        return []


acts = _load()
undo = {}  # how to take back a note or an edit, by id. Lasts until the app quits
on_change = lambda: None


def add(heard, what, detail="", is_held=False, taking_back=None):
    global acts
    act = Act(heard, what, detail[:2000], is_held)
    if taking_back:
        undo[act.id] = taking_back
    acts = [*acts, act][-LIMIT:]
    _save()


def take_back(act):
    action = undo.pop(act.id, None)
    is_done = bool(action and action())
    add(act.heard, f"Undone: {act.what.lower()}" if is_done else "Couldn't undo it, because it has changed since", act.detail, is_held=not is_done)


def clear():
    global acts
    acts = []
    undo.clear()
    _save()


def _save():
    files.write(_file(), json.dumps([asdict(act) for act in acts]))
    on_change()


def title(step):
    return {"PowerShell": "Ran a command", "Bash": "Ran a command", "Write": "Wrote a file", "Edit": "Changed a file", "MultiEdit": "Changed a file",
            "NotebookEdit": "Changed a file", "Read": "Read a file", "Grep": "Searched files", "Glob": "Searched files", "WebSearch": "Searched the web",
            "WebFetch": "Read a web page", "Task": "Started a helper", "Agent": "Started a helper"}.get(step.tool, step.tool)


# For a bug report. It leaves out requests and answers, but an error can name a file.

errors, _times, _parts, _last = [], [], [], 0.0


def error(text):
    if text := text.strip():
        errors.append(f"{time.strftime('%H:%M:%S')} {text[-1500:]}")
        del errors[:-5]


def began(quiet):
    """How long each part of the last answers took: the wait after the last word, the transcript, the AI and the voice."""
    global _parts, _last
    _parts, _last = [f"waited {min(quiet, 99):.1f} s"], time.monotonic()


def reached(part, is_end=False):
    global _parts, _last
    if not _parts or any(p.startswith(part + " ") for p in _parts):
        return
    _parts.append(f"{part} {min(time.monotonic() - _last, 99):.1f} s")
    _last = time.monotonic()
    if is_end:
        _times.append(", ".join(_parts))
        del _times[:-5]
        _parts = []


def report(version):
    """Slow: call it off the main thread."""
    import provider as ai, updates
    name = settings.get("provider")
    text = "\n".join([f"Eris {updates.version()}, Windows {platform.version()}, Python {platform.python_version()}",
                      f"{ai.title(name)}: {version or 'not found'}, model {settings.get(name + 'Model')}, thinking {settings.get('effort')}",
                      "Last answers:", *(_times or ["none"]), "Last errors:", *(errors or ["none"])])
    return text.replace(str(Path.home()), "~").replace(os.environ.get("USERNAME") or "\0", "user")

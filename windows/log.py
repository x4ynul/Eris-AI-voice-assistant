"""A short log for bug reports, one JSON object per line. It names what went wrong and never what was said, read or typed: the events are
written in this program (`check` makes sure of that), and of a problem only its kind and its place in the program are kept."""
import json, os, sys, threading, time, traceback
from pathlib import Path

LIMIT = 200_000  # bytes. The one before is kept as well
file = None  # set once the app opens, so that a self-check writes nothing
_lock = threading.Lock()


def _describe(problem):
    number = getattr(problem, "winerror", None) or getattr(problem, "errno", None)
    ours = [step for step in traceback.extract_tb(problem.__traceback__) if Path(step.filename).parent == Path(__file__).parent]
    return " ".join([type(problem).__name__, *([str(number)] if isinstance(number, int) else []), *([f"in {Path(ours[-1].filename).name}:{ours[-1].lineno}"] if ours else [])])


def add(event, problem=None, **numbers):
    if sys.stderr:
        print(event, repr(problem) if problem else "", file=sys.stderr)  # only seen by someone who starts it in a console
    import privacy
    if not file or privacy.is_on:
        return
    line = {"time": time.strftime("%Y-%m-%dT%H:%M:%S"), "event": event, **{name: round(float(number), 1) for name, number in numbers.items()}}
    if problem:
        line["problem"] = _describe(problem)
    with _lock:
        try:
            file.parent.mkdir(parents=True, exist_ok=True)
            if file.exists() and file.stat().st_size > LIMIT:
                os.replace(file, _old())
            with open(file, "a", encoding="utf-8") as out:
                out.write(json.dumps(line) + "\n")
        except OSError:
            pass  # there is nowhere to say so


def _old():
    return file.with_suffix(".old.jsonl")


def recent():
    try:
        return "\n".join(file.read_text("utf-8").splitlines()[-20:]) if file else ""
    except OSError:
        return ""


def start(place):
    """Also takes the errors that nothing caught. Python would print them, with whatever they quote."""
    global file
    file = place / "log.jsonl"
    try:
        (place / "eris.log").unlink(missing_ok=True)  # up to version 1.2.2, it could quote requests
    except OSError:
        pass
    if sys.stderr is None:  # started from the Start menu, so there is no console
        sys.stdout = sys.stderr = open(os.devnull, "w", encoding="utf-8")
    sys.excepthook = lambda kind, problem, trace: add("something unexpected", problem)
    threading.excepthook = lambda what: add("something unexpected", what.exc_value)


def check():
    import ast, tempfile
    from unittest import mock
    global file, LIMIT
    secret, limit = "sk-ant-secret", LIMIT
    with tempfile.TemporaryDirectory() as place, mock.patch.object(sys, "stderr", None):
        try:
            file = Path(place) / "log.jsonl"
            try:
                raise PermissionError(13, secret, f"C:/{secret}.txt")
            except PermissionError as problem:
                add("a note was not saved", problem, seconds=1.26)
            line = json.loads(file.read_text("utf-8"))
            assert line["seconds"] == 1.3 and line["problem"].startswith("PermissionError 13 in log.py:") and secret not in recent(), line
            LIMIT = 10
            add("opened")
            assert "opened" in recent() and "note" not in recent() and _old().exists()
        finally:
            file, LIMIT = None, limit
    # Whatever reaches the log is a text from this program: never a variable, which could hold a request.
    for source in Path(__file__).parent.glob("*.py"):
        for call in (node for node in ast.walk(ast.parse(source.read_text("utf-8"))) if isinstance(node, ast.Call)):
            name = ast.unparse(call.func)
            if source.name == "activity.py" and ast.unparse(call) == "log.add(event)":
                continue  # passes on what `activity.error` got, and its callers are looked at here
            if name in ("log.add", "activity.error", "activity.reached") or (source.name == "log.py" and name == "add"):
                assert call.args and isinstance(call.args[0], ast.Constant), f"{source.name}:{call.lineno} could log what someone said"
            assert not (source.name != "log.py" and name == "print" and "stderr" in ast.unparse(call)), f"{source.name}:{call.lineno} prints past the log"

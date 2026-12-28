"""Saves files aside, one after the other, so that a slow disk or a virus scanner never freezes the app."""
import os, queue, threading, time
import log

_work = queue.Queue()


def write(file, text, then=lambda problem: None):
    """Calls then(what went wrong, or None) on the thread that saves."""
    def work():
        try:
            save(file, text)
        except (OSError, ValueError) as problem:  # ValueError: half an emoji
            then(problem)
            raise
        then(None)
    _work.put(work)


def remove(*files):
    _work.put(lambda: [file.unlink(missing_ok=True) for file in files])


def do(action):
    _work.put(action)


def finish():
    """Waits until everything is saved."""
    _work.join()


def save(file, text):
    """At once, on the thread that calls it."""
    file.parent.mkdir(parents=True, exist_ok=True)
    draft = file.with_suffix(".tmp")  # a crash halfway must not lose the old one
    try:
        draft.write_text(text, "utf-8")
        replace(draft, file)
    except (OSError, ValueError):
        draft.unlink(missing_ok=True)
        raise


def replace(draft, file):
    """A virus scanner may hold a new file for a moment."""
    for attempt in range(5):
        try:
            return os.replace(draft, file)
        except OSError:
            if attempt == 4:
                raise
            time.sleep(0.1)


def _run():
    while True:
        action = _work.get()
        try:
            action()
        except Exception as problem:  # the next ones still have to be saved
            log.add("a file was not saved or removed", problem)
        finally:
            _work.task_done()


threading.Thread(target=_run, daemon=True).start()

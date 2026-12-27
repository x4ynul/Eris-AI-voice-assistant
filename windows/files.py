"""Saves files aside, one after the other, so that a slow disk or a virus scanner never freezes the app."""
import os, queue, sys, threading, time

_work = queue.Queue()


def write(file, text):
    _work.put(lambda: _write(file, text))


def remove(*files):
    _work.put(lambda: [file.unlink(missing_ok=True) for file in files])


def finish():
    """Waits until everything is saved."""
    _work.join()


def _write(file, text):
    file.parent.mkdir(parents=True, exist_ok=True)
    draft = file.with_suffix(".tmp")  # a crash halfway must not lose the old one
    draft.write_text(text, "utf-8")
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
        except OSError as problem:
            print("saving:", problem, file=sys.stderr)
        finally:
            _work.task_done()


threading.Thread(target=_run, daemon=True).start()

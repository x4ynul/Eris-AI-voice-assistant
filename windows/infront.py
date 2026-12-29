"""What the user asks about something in front of them: the text they selected, the clipboard, a window, a picture file or an error.
It is read for that one request and forgotten after it. The sentences are in reading.py. The same as in Sources/InFront.swift."""
import os, re, threading, time, uuid
from dataclasses import dataclass
from pathlib import Path
import activity, brain, fault, guard, look, mark, reading, selected, settings, talks, timeline, wakeword
from reading import Refusal

FAILED = "I couldn't look at that window."
OFFER = "Say “copy that”, and I'll copy it."
SHARP = 2600  # the longest side of a picture that is only read here: more than the AI gets, and no more than every Windows can read


@dataclass
class Seen:
    text: str
    source: str  # such as "the text that the user selected in Word"
    did: str  # for the activity, which never gets the text
    place: str = ""
    change: object = None  # selected.Change


# Files that the user names

_ENDINGS = {".png", ".jpg", ".jpeg", ".heic", ".heif", ".tif", ".tiff", ".bmp", ".gif", ".webp"}


def _folders():
    from PySide6.QtCore import QStandardPaths as Paths  # they may be in OneDrive
    kinds = Paths.StandardLocation
    return [Path(Paths.writableLocation(kind)) for kind in (kinds.DesktopLocation, kinds.DownloadLocation, kinds.PicturesLocation, kinds.DocumentsLocation)] + [Path(str(guard.WORKSPACE)), Path(str(guard.REPORTS))]


def find(name, folders=None, is_fine=None):
    """By its path, or by its name in the usual folders, the newest one first. "Receipt" also finds "receipt.png". Never on another computer: Windows would sign in there."""
    is_fine = is_fine or guard.is_ordinary

    def is_picture(file):
        try:
            return file.suffix.lower() in _ENDINGS and is_fine(str(file)) and is_fine(str(file.resolve())) and file.is_file()
        except (OSError, RuntimeError, ValueError):
            return False
    if name.startswith(("//", "\\\\")):
        return None
    if re.match(r"[~/\\]|[A-Za-z]:", name):
        file = Path(os.path.abspath(os.path.expanduser(name)))
        return file if is_picture(file) else None
    found, wanted = [], wakeword.words(name)
    for folder in _folders() if folders is None else folders:
        try:
            found += [file for file in folder.iterdir() if not file.name.startswith(".") and wanted in (wakeword.words(file.name), wakeword.words(file.stem)) and is_picture(file)]
        except OSError:
            continue
    return max(found, key=lambda file: file.stat().st_mtime, default=None)


def picture_text(file):
    """Not on the main thread."""
    from PySide6.QtCore import QBuffer, QIODevice, Qt
    from PySide6.QtGui import QImageReader
    try:
        if file.stat().st_size > 50_000_000:
            raise Refusal(f"{file.name} is too large for me to read.")
        data = file.read_bytes()
    except OSError:
        raise Refusal(f"I couldn't open {file.name} as a picture.") from None
    reader = QImageReader(str(file))
    reader.setAutoTransform(True)  # a photo taken upright
    if not (image := reader.read()).isNull():  # else Windows may still know the format
        if max(image.width(), image.height()) > SHARP:
            image = image.scaled(SHARP, SHARP, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation)
        buffer = QBuffer()
        buffer.open(QIODevice.OpenModeFlag.WriteOnly)
        image.save(buffer, "PNG")
        data = bytes(buffer.data())
    lines = look.lines(data)
    if lines is None:
        raise Refusal(f"I couldn't open {file.name} as a picture.")
    if not lines:
        raise Refusal(f"I can't read any text in {file.name}.")
    return "\n".join(text for text, _ in lines)[:reading.MOST]


class InFront:
    def __init__(self, app):
        self.app, self.rewriting, self.found = app, None, None  # the request that writes a new text; where an error was seen

    def asked(self, words, typed=False):
        app, wish = self.app, reading.wish(words)
        if not wish:
            return False
        if wish.act == "show":
            return self._point(words)
        if wish.of == "answer":
            last = next((entry for entry in reversed(app.state.log) if not entry.from_user), None)
            if not last:
                return app._reply(words, "There is no answer yet that I could copy.")
            selected.write_clipboard(last.text)
            activity.add(words, "Copied an answer", "To the clipboard")
            app._fall_silent()
            app.show("idle", "Copied")  # not in the conversation, or the next one would copy this
            app.settle(1200)
            return True
        file = find(wish.name) if wish.of == "picture" else None
        if wish.of == "picture" and not file and "." not in wish.name:
            return False  # perhaps it was no name
        app._fall_silent()
        turn = app.looking
        app.show("thinking", words, replacing=typed)

        def seen(one):
            activity.add(words, one.did, one.place)
            if wish.act == "say":
                app._replied(words, timeline.Reply(reading.shown(one.text), is_private=True, is_outside=True), typed)
            elif wish.act == "copy":
                selected.write_clipboard(one.text)
                app._reply(words, f"I copied the text, {len(one.text.split())} words.")
            elif wish.act == "rewrite":
                self._rewrite(words, one)
            else:
                app.ask(words, typed, read=reading.note("answer", one.source, one.text))
        if wish.act == "error":
            self._explain(wish, words, typed, turn)
        elif wish.of == "clipboard":
            try:
                seen(Seen(selected.read_clipboard(), "the text on the user's clipboard", "Read the clipboard"))
            except Refusal as refusal:
                app._refuse_to_look(words, refusal.words)
        elif wish.of == "picture":
            def read():
                if not file:
                    raise Refusal(f"I can't find a picture called “{wish.name}” on your desktop or in Downloads, Pictures or Documents. Tell me where it is, such as C:\\Projects\\{wish.name}.")
                return Seen(picture_text(file), f"the text in the picture {file.name}", "Read a picture", str(file))
            self._aside(words, turn, read, seen)
        elif wish.of == "selection":
            def read():
                window, _, name = look.front()
                text, change = selected.read(window, name)
                return Seen(text, f"the text that the user selected in {name}", "Read the selected text", name, change)
            self._aside(words, turn, read, seen)
        else:
            def read(lines, name, *_):
                if not lines:
                    raise Refusal("I can't read any text in that window." if lines is not None else "I couldn't read the text in that window.")
                return Seen("\n".join(text for text, _ in lines), f"the text in the window of {name}", "Read the text in a window", name)
            self._window(words, turn, read, seen)
        return True

    def _aside(self, words, turn, work, then, failed=None):
        """Works on a thread of its own, and goes on only if nothing else was asked meanwhile."""
        app = self.app
        failed = failed or (lambda reason: app._refuse_to_look(words, reason))

        def run():
            try:
                came, reason = work(), None
            except Refusal as refusal:
                came, reason = None, refusal.words
            except Exception as problem:  # a program may answer in any way. Its text must not get into the log
                activity.error("something in front was not read", f"Reading what is in front: {type(problem).__name__}")
                came, reason = None, FAILED
            app.post(lambda: app.looking == turn and (failed(reason) if reason else then(came)))
        threading.Thread(target=run, daemon=True).start()

    def _window(self, words, turn, work, then, failed=None):
        """The same with (what stands in a picture of the front window, its app, the window, its frame)."""
        app = self.app
        failed = failed or (lambda reason: app._refuse_to_look(words, reason))
        try:
            place = look.front()[0]
            import win
            frame = win.bounds_of(place)

            def taken(picture, name):
                if app.looking != turn:
                    return
                if picture is None:
                    return failed(name)
                self._aside(words, turn, lambda: work(look.lines(picture), name, place, frame), then, failed)
            look.take(app.own_windows(), taken, SHARP)
        except Refusal as refusal:
            failed(refusal.words)
        except OSError:
            failed(FAILED)

    # A new text for the old one

    def _rewrite(self, words, seen):
        """The AI writes it apart from the conversation. It replaces the old one only after an OK."""
        app = self.app
        if app.brain.is_full:
            return app._reply(words, settings.mode()["refusal"])
        app._add(talks.Entry(True, words))
        over = []

        def done(reply, problem):
            over.append(True)
            self.rewriting = None
            if problem != brain.STOPPED:
                self._rewritten(words, seen, reply, problem)
        job = app.brain.work(words, brain.Job(words, False), True, done, read=reading.note("rewrite", seen.source, seen.text))
        if not over:
            self.rewriting = job

    def _rewritten(self, words, seen, reply, problem):
        app = self.app
        if problem:
            return app.tell(problem[:1].upper() + problem[1:] + ("" if problem.endswith(".") else "."))
        new = reading.cleaned(reply, seen.text)
        if not new:
            return app.tell("I got no new text for that, so I left it as it is.")
        if new == seen.text:
            return app.tell("There is nothing to change in it.")
        entry = talks.Entry(False, new, is_secret=True, is_outside=True)
        talks.leave_out(entry)  # it says what the user's text said
        app._add(entry)
        change = seen.change
        if not change or not change.can_replace:
            return app.tell((f"{new}\n" if len(new) <= 300 else "The new text is in our conversation. ") + OFFER, is_logged=False)

        def replaced(problem):
            if problem:
                return app.tell(f"{problem} {OFFER}", is_logged=False)
            activity.add(words, "Changed the selected text", f"the text in {change.app}", level=2, group=uuid.uuid4().hex, taking_back=activity.Undo({}, is_secret=True, selection=change))
            app.tell("Done. Say “undo all of that” to take it back.", is_logged=False)

        def work():
            try:
                problem = change.replace(new)
            except Exception as trouble:
                activity.error("the selected text was not replaced", f"Replacing the selected text: {type(trouble).__name__}")
                problem = f"I couldn't change the text in {change.app}."
            app.post(lambda: replaced(problem))

        def answered(is_allowed, span):
            if not is_allowed:
                return activity.add(words, "Held back: replacing the selected text", change.app, is_held=True, level=2)
            threading.Thread(target=work, daemon=True).start()
        app._put(brain.Job(words, False), f"replace the selected text in {change.app}", new, answered)
        app.ask_for_consent()

    # Errors

    def _explain(self, wish, words, typed, turn):
        """The AI gets only the text of the error, not the window. Without one, "this error" is shown to it as "look at this" would."""
        app = self.app

        def found(came):
            if not came:
                return app._look(words, typed, is_sure=True) if wish.is_sure else app.ask(words, typed)
            text, name, spot = came
            activity.add(words, "Read an error in a window", name)
            if app.ask(words, typed, read=reading.note("error", f"the window of {name}", text)):
                self.found = spot

        def failed(reason):  # it may not be about the screen at all
            return app._refuse_to_look(words, reason) if wish.is_sure else app.ask(words, typed)

        def in_elements():
            window, _, name = look.front()
            try:
                return fault.in_elements(window, name)
            except OSError:  # a picture still shows it
                return None
        self._aside(words, turn, in_elements, lambda came: found(came) if came else
                    self._window(words, turn, lambda lines, name, window, frame: fault.in_picture(lines or [], name, window, frame), found, failed), failed)

    def _point(self, words):
        """"Show me where", right after an error was explained. Otherwise it is about something else."""
        app, spot = self.app, self.found
        if not spot or time.monotonic() - spot.at > 600:
            return False
        app._fall_silent()

        def show(box):
            mark.show(box, spot.window)
            app.show("idle", "Here")
            app.settle(1500)
        self._aside(words, app.looking, lambda: fault.now(spot), show, lambda reason: app._reply(words, reason))
        return True


def check():
    """With an app and an AI that are only pretended."""
    import tempfile
    from types import SimpleNamespace
    from unittest import mock
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder).resolve()
        for name in ("Receipt 3.png", "receipt 3.txt", "secret.png"):
            (folder / name).write_text("x")
        there = lambda name: (file := find(name, [folder], lambda path: "secret" not in path)) and file.name
        assert there("receipt 3") == there("Receipt 3.PNG") == there(str(folder / "Receipt 3.png")) == "Receipt 3.png"
        assert not any(there(name) for name in ("receipt", "secret.png", str(folder / "receipt 3.txt"), str(folder / "secret.png"), "//server/a.png", "\\\\server\\a.png"))

    said, told, asked, put, works = [], [], [], [], []
    app = SimpleNamespace(state=SimpleNamespace(log=[]), looking=0, post=lambda action: action(), show=lambda *a, **k: None, settle=lambda *a: None, own_windows=list, ask_for_consent=lambda: None,
                          _fall_silent=lambda: None, tell=lambda news, is_logged=True: told.append(news), _look=lambda *a, **k: asked.append("look"),
                          ask=lambda words, typed=False, read=None: asked.append(read) or True, _put=lambda job, concern, detail, answered, level=2: put.append((concern, detail, answered)))
    app._add = lambda *entries: app.state.log.extend(entries)
    app._reply = app._refuse_to_look = lambda words, reply: said.append(reply) or True
    app._replied = lambda words, reply, typed: said.append(reply) or True

    def work(prompt, parent, has_read_others, done, read=None):
        works.append((has_read_others, read, done))
        return "job"
    app.brain = SimpleNamespace(is_full=False, work=work)
    one = InFront(app)

    class Now:  # a thread that is over at once
        def __init__(self, target, daemon):
            self.start = target
    change = SimpleNamespace(can_replace=True, app="Notepad", replace=lambda new: None)
    spot = fault.Spot(1, (0, 0, 9, 9), 7, (0, 0, 99, 99))
    before, activity.is_checking = activity.acts, True
    try:
        with (mock.patch.object(threading, "Thread", Now), mock.patch.object(look, "front", lambda: (7, "", "Notepad")), mock.patch.object(selected, "read", lambda *_: ("helo", change)),
              mock.patch.object(selected, "read_clipboard", lambda: "copied"), mock.patch.object(selected, "write_clipboard", lambda text: said.append("copied: " + text)),
              mock.patch.object(fault, "in_elements", lambda *_: ("Disk failed", "Notepad", spot)), mock.patch.object(fault, "now", lambda spot: spot.box), mock.patch.object(mark, "show", lambda box, window: said.append(box))):
            assert not one.asked("What's the weather?") and not one.asked("Show me where")
            assert one.asked("Copy that") and "no answer" in said.pop()
            assert one.asked("What's on my clipboard?") and said[-1].text == "copied" and said.pop().is_private
            assert one.asked("Explain the selected text") and asked.pop().endswith("\nhelo")
            assert one.asked("Fix the spelling of the selected text") and works[0][0] and works[0][1].endswith("\nhelo") and one.rewriting == "job"
            works[0][2]("Hello", None)
            assert put[0][:2] == ("replace the selected text in Notepad", "Hello") and app.state.log[-1].is_secret and app.state.log[-1].is_outside and one.rewriting is None
            put[0][2](False, None)
            assert activity.acts[-1].is_held and not told
            put[0][2](True, None)
            assert told.pop().startswith("Done.") and activity.acts[-1].what == "Changed the selected text" and "Hello" not in activity.acts[-1].detail
            assert one.asked("Copy that") and said.pop() == "copied: Hello"
            change.can_replace = False
            works[0][2]("Hello", None)
            assert told.pop() == f"Hello\n{OFFER}"
            works[0][2]("", brain.STOPPED)
            assert not told
            assert one.asked("What does this error mean?") and asked.pop().endswith("\nDisk failed") and one.found is spot
            assert one.asked("Show me where") and said.pop() == (0, 0, 9, 9)

            def refuse(*_):
                raise Refusal("not here")
            with mock.patch.object(look, "front", refuse):
                assert one.asked("What does this error mean?") and said.pop() == "not here" and not asked
                assert one.asked("Why does it say that?") and asked.pop() is None  # an ordinary question
                assert one.asked("Copy the text in this window") and said.pop() == "not here"
    finally:
        activity.acts, activity.is_checking = before, False
        activity.tidy()

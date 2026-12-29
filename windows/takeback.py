"""Everything that one request, or one run of a skill, has changed and that can be taken back."""
import json, os, re, time
from dataclasses import dataclass
import activity, wakeword

_FILES = ("Moved a file", "Copied a file", "Wrote a file", "Changed a file")
WORDLESS = "that didn't work"


# Understanding

_REQUEST = "(?:(?:that|this|the|my|your)(?: (?:last|latest|previous|whole|entire))?|last) (?:request|task|command|skill|run|job)"
_ALL = (rf"(?:(?:all|everything) (?:of |from |in )?(?:that|this|it|{_REQUEST})|everything|everything (?:that )?(?:you|you ve|you have) (?:just )?(?:did|done|changed)(?: (?:just now|there|for {_REQUEST}))?"
        rf"|all (?:of )?(?:(?:the|those|these|your) )?(?:last )?changes(?: (?:you (?:just )?made|from {_REQUEST}))?|the (?:whole|entire) (?:thing|request|task)|all (?:that )?you (?:just )?(?:did|changed))")
_SHORT = "(?:the|your|my|that) (?:last|latest|previous|whole|entire) (?:request|task)|what you(?: ve| have)? (?:just )?(?:did|done|changed)"
_MEANT = re.compile(rf"(?:undo|revert|reverse|take back|roll back) (?:{_ALL}|{_SHORT})|(?:take|roll) {_ALL} back|(?:take|put) (?:it all|everything|all of it) back")


def is_meant(text):
    said = re.sub(r"^((please|hey|ok|okay|now) )+|( (please|now|again))+$", "", wakeword.remainder(text))
    return bool(_MEANT.fullmatch(re.sub(r"^(can|could|would|will) you (please )?", "", said)))


def latest():
    """The newest one that changed something which can still be taken back."""
    return next((whole(act.group) for act in reversed(activity.acts) if act.group and activity.can_undo(act)), None)


def nothing():
    """Why there is nothing to do."""
    last = next((act.group for act in reversed(activity.acts) if act.group), None)
    stays = whole(last).stays if last else ""
    return "There is no file or note that I could put back." + (f" The last request also did this, which I can't take back: {stays}." if stays else "")


def groups(acts):
    """The groups with more than one change, and the newest line of each: that is where the button goes."""
    counts, first = {}, {}
    for act in reversed(acts):
        if act.group:
            first.setdefault(act.group, act.id)
            counts[act.group] = counts.get(act.group, 0) + activity.can_undo(act)
    return {group: id for group, id in first.items() if counts[group] > 1}


# Saying what will happen

def _stays(acts):
    """"2 commands and 1 everyday command": they were done, and what they sent or opened can't come back."""
    gone = [(act.what[8:].lower(), act.detail) for act in acts if act.what.startswith("Undone: ")]  # those are back already
    counts = dict.fromkeys(("command", "everyday command", "other action", "change I kept no copy for"), 0)
    for act in acts:
        if act.is_held or activity.can_undo(act) or act.look and act.look == act.was:  # nothing was written
            continue
        if act.what.startswith("Ran a command"):
            counts["command"] += 1
        elif act.what == "Did it without the AI":
            counts["everyday command"] += 1
        elif act.what.startswith(("mcp__", "Used a connection")):
            counts["other action"] += 1
        elif act.what.startswith((*_FILES, "Remembered something", "Forgot something")):
            if (act.what.lower(), act.detail) in gone:
                gone.remove((act.what.lower(), act.detail))
            else:
                counts["change I kept no copy for"] += 1
    parts = [f"{count} {what if count == 1 else what.replace('change', 'changes') if what.startswith('change') else what + 's'}" for what, count in counts.items() if count]
    return " and ".join(filter(None, [", ".join(parts[:-1]), *parts[-1:]]))


def _name(act):
    undo = activity.way_back(act) if act.what.startswith(_FILES) else None
    return os.path.basename(undo.path) if undo and undo.path else act.detail


@dataclass
class Whole:
    group: str
    heard: str
    changes: list  # the last one first
    stays: str  # what can't be taken back, such as "2 commands", or nothing

    def needs_ok(self, now=None):
        """One change that was just made is taken back at once. Anything else is shown first."""
        last = next((act.group for act in reversed(activity.acts) if act.group), None)
        return len(self.changes) > 1 or last != self.group or (now or time.time()) - (self.changes[0].time if self.changes else 0) > 3600

    @property
    def _count(self):
        return "1 change" if len(self.changes) == 1 else f"{len(self.changes)} changes"

    @property
    def concern(self):
        return f"take back {self._count}"

    @property
    def question(self):
        return f"Undo {self._count} from “{self.heard[:60]}”?"

    @property
    def detail(self):
        lines = [f"{act.what.split(',')[0]}: {_name(act)}" for act in self.changes[:12]] + ([f"and {len(self.changes) - 12} more"] if len(self.changes) > 12 else [])
        return "\n".join([f"From “{self.heard[:100]}”:", *lines, *([f"This can't be taken back: {self.stays}."] if self.stays else [])])

    def take_back(self):
        """The last change first. What can't be taken back is named, and the rest goes on."""
        failed, names = [], [_name(act) for act in self.changes]
        for act, name in zip(self.changes, names):
            if problem := activity.take_back(act):
                failed.append(f"{name}: {problem.partition(', because ')[2] or WORDLESS}")
        if failed:
            said = f"I took back {len(self.changes) - len(failed)} of {self._count}. These stay as they are. {'; '.join(failed)}."
        else:
            said = f"I took back the change to {names[0]}." if len(names) == 1 else f"I took back all {self._count}."
        return said + (f" What can't be taken back: {self.stays}." if self.stays else "")


def whole(group):
    """None if nothing is known of it any more."""
    mine = [act for act in activity.acts if act.group == group]
    if not mine:
        return None
    first = next((act for act in mine if act.heard != "Something private"), mine[0])
    return Whole(group, first.heard, [act for act in reversed(mine) if activity.can_undo(act)], _stays(mine))


def check():
    import tempfile
    from pathlib import Path
    from unittest import mock
    import files, memory, provider, settings, worker

    def bin(file):
        file.unlink()
        return True
    before = activity.acts, activity._undo, activity._kept, activity.on_change
    with tempfile.TemporaryDirectory() as place, mock.patch.object(memory, "trash", bin), mock.patch.object(settings, "folder", Path(place)), mock.patch.object(activity, "is_checking", True):
        try:
            activity.acts, activity._undo, activity._kept, activity.on_change = [], {}, set(), lambda: None
            at = lambda name: Path(place, name)
            text = lambda name: at(name).read_text() if at(name).exists() else None

            def edit(name, new, group):
                """As with an AI: allowed first, written then, and noted at its next sign of life."""
                old = at(name).read_bytes() if at(name).exists() else None
                activity.add("tidy up", "Wrote a file" if old is None else "Changed a file", str(at(name)), taking_back=activity.Undo({str(at(name)): old}), group=group)
                at(name).write_text(new)
                activity.note_looks()
            for name in "abcm":
                at(name).write_text(name + "0")
                os.utime(at(name), (1, 1))  # Windows' clock is coarse: written twice at once, a file of the same size looks unchanged
            for name, new in (("a", "a1"), ("a", "a2 longer"), ("b", "b1"), ("new", "n1")):
                edit(name, new, "1")
            activity.add("tidy up", "Ran a command", "dir", group="1")
            edit("c", "c1", "2")  # the same words, but another request
            assert latest().group == "2" and not latest().needs_ok() and list(groups(activity.acts)) == ["1"]
            os.rename(at("m"), at("m2"))
            activity.add("tidy up", "Moved a file", "m → m2", taking_back=activity.Undo({}, moved=(str(at("m")), str(at("m2")), False)), group="1")
            at("b").write_text("newer work of the user")
            one = whole("1")
            assert len(one.changes) == 5 and one.stays == "1 command" and one.needs_ok() and "This can't be taken back: 1 command." in one.detail, one.detail
            said = one.take_back()
            assert said.startswith("I took back 4 of 5 changes.") and "b: it has changed since" in said, said
            assert [text(name) for name in ("a", "b", "c", "new", "m", "m2")] == ["a0", "newer work of the user", "c1", None, "m0", None]
            # What failed can be tried again, and what is back is not counted as lost.
            assert len(whole("1").changes) == 1 and whole("1").stays == "1 command", whole("1")
            # An earlier change on its own, though Eris has changed the file again: nothing of the user's is lost.
            edit("c", "c2", "2")
            assert activity.take_back(next(act for act in activity.acts if act.group == "2")) is None and text("c") == "c0"
            # What the user wrote between two changes of Eris stays, whichever is taken back.
            at("t").write_text("orig"); edit("t", "e1", "3"); at("t").write_text("work of the user"); edit("t", "e2 longer", "3")
            kept = whole("3").take_back()
            assert kept.startswith("I took back 1 of 2") and text("t") == "work of the user", kept
            at("t").write_text("orig"); edit("t", "e1", "3"); at("t").write_text("work of the user"); edit("t", "e2 longer", "4")
            assert activity.take_back([act for act in activity.acts if act.group == "3" and activity.can_undo(act)][-1]) == activity.Undo.CHANGED and text("t") == "e2 longer"
            # A change that failed leaves nothing to take back, whatever the user does to the file then.
            activity.add("x", "Changed a file", str(at("t")), taking_back=activity.Undo({str(at("t")): b"e2 longer"}, use="u1"), group="4")
            activity.note_looks("4", ["u0"])
            assert activity.can_undo(activity.acts[-1])
            activity.note_looks("4", ["u1"])
            at("t").write_text("work of the user")
            assert not activity.can_undo(activity.acts[-1]) and provider.parse('{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"u1","is_error":true}]}}') == [("finished", ["u1"])]
            # A new file that was there at once, and that the user has worked on.
            at("version").write_text("v1")
            activity.add("x", "Wrote a file", str(at("version")), taking_back=activity.Undo({str(at("version")): None}), group="4", is_done=True)
            at("version").write_text("v1 and more")
            assert activity.take_back(activity.acts[-1]) == activity.Undo.CHANGED and text("version") == "v1 and more"
            # A copy that the user went on with stays.
            worker._transfer(str(at("a")), str(at("a copy")), True)
            activity.add("x", "Copied a file", "a", taking_back=activity.Undo({}, moved=(str(at("a")), str(at("a copy")), True)), group="3")
            at("a copy").write_text("more")
            assert activity.take_back(activity.acts[-1]) == activity.Undo.CHANGED and text("a copy") == "more"
            for i in range(3):
                edit(f"many{i}", "x", "2")
            assert "I took back all" in whole("2").take_back() and text("many1") is None
            moved = activity.Undo.load(activity.Undo({}, moved=("a", "b", True)).dump())
            assert tuple(moved.moved) == ("a", "b", True) and activity.Undo.load('[{"a": null}, null]').moved is None and activity.Act("x", "y").group is None
        finally:
            activity._expected.clear()
            files.finish()
            activity.acts, activity._undo, activity._kept, activity.on_change = before


def check_shared(file):
    """The same sentences hold both systems to the same understanding."""
    import teach
    cases = json.loads(file.read_text("utf-8"))["undo"]
    for text in cases["yes"]:
        assert is_meant(text) and teach.is_taken(wakeword.words(text)), text
    for text in cases["no"]:
        assert not is_meant(text), text

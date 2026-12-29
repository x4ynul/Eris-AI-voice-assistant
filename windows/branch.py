""""Go back to when we talked about the budget and try another way": goes on from there in a copy. The first conversation stays as it is. The same as Sources/Branch.swift."""
import json, re, uuid
from dataclasses import replace
import privacy, recall, resume, talks, wakeword

DONE = "Here we are again. What shall we try instead? The first conversation stays as it was."
MISSING = "I found no saved conversation where we talked about that."
UNCLEAR = "Which conversation do you mean? Say it like “go back to when we talked about the budget and try another way”."
IN_PRIVATE = "In a private session I can't go back to a conversation, and nothing of this one is kept. End the private session first."
# For the AI, with the next request.
NOTE = "The user went back to this point of an earlier conversation, to try another way from here. What came after it is left out"

_BACK = (r"(?:(?:let|let us|let s|i want to|i d like to) )?(?:go|jump|take me|take us|bring me) back to "
         r"(?:(?:when|where|the (?:point|moment|part|place|time)(?: when| where)?) we (?:(?:just )?(?:talked|spoke|chatted) about|were (?:talking|speaking|chatting) about|discussed|were discussing)|(?:the|our) (?:conversation|talk|chat|discussion) about) ")
# "Again" at the end is gone already, so "try" may stand alone.
_WAY = (r" (?:and |then |and then )(?:let s |let us )?(?:(?:try|do|take|go)(?: it| that| this)?(?: again)? (?:(?:in |with )?(?:another|a different|some other) (?:way|approach|direction|route|idea)|differently|something else)|try(?: it| that| this)?"
        r"|(?:start|begin) (?:over|again|over again|anew)(?: from there| from here)?|(?:branch|fork)(?: off)?(?: from there| from here)?)")
_WHOLE = re.compile(f"{_BACK}(.+?){_WAY}")


def topic(text):
    """What it was about, in plain words, or None if the sentence means something else."""
    found = _WHOLE.fullmatch(resume.plain(text))
    return found and found[1]


def _stems(words):
    return {word[:-1] if len(word) > 3 and word.endswith("s") else word for word in words}


def find(about, among):
    """The latest conversation where the user spoke of it, up to the first answer about it. Only if there is none, one where Eris did."""
    wanted = _stems(recall.terms(about))
    for is_user in (True, False):
        for talk in among:
            for at, entry in enumerate(talk.entries):
                if entry.from_user == is_user and wanted <= _stems(wakeword.words(entry.text).split()) and not topic(entry.text):
                    return talk, next((i for i in range(at + 1, len(talk.entries)) if talk.entries[i].from_user), len(talk.entries))
    return None


def copy(talk, end):
    """Its entries keep what is known about them: that they are private, or may come from others. Claude's own copy belongs to the first one."""
    return talks.Talk(uuid.uuid4().hex, [replace(entry, id=uuid.uuid4().hex) for entry in talk.entries[:end]], is_branch=True)


def reply(text, among=None, is_private=None):
    """None if the sentence means something else, words to say, or the new branch and the first conversation."""
    about = topic(text)
    if not about:
        return None
    if privacy.is_on if is_private is None else is_private:
        return IN_PRIVATE
    if not recall.terms(about):
        return UNCLEAR
    found = find(about, talks.everything if among is None else among)
    return (copy(*found), found[0]) if found else MISSING


def check():
    """With made-up conversations in a folder of their own."""
    import tempfile
    from pathlib import Path
    from unittest import mock
    import brain, files, settings
    say, go = talks.Entry, "Go back to when we talked about the budgets and try another way"
    log = [say(True, "Plan a trip to Rome"), say(False, "By train?"), say(True, "What about the budget?"), say(False, "900 euros.", True, is_outside=True, ai="x"),
           say(True, "Is the budget for two?"), say(False, "Yes.")]
    other = talks.Talk("other", [say(True, go), say(False, "The budget? None.")])
    with tempfile.TemporaryDirectory() as place, mock.patch.object(settings, "folder", Path(place)), mock.patch.object(talks, "everything", []), mock.patch.dict(settings._values, saveTalks=True), \
            mock.patch.object(talks, "on_change", lambda: None), mock.patch.object(privacy, "is_on", False):
        try:
            talks.start_new()
            talks.keep(log)
            id = talks.current
            talks.add_session("s", id)
            first = talks.everything[0]
            new, source = reply(go, [other, first])
            assert source.id == id != new.id and new.sessions == [] and [e.text for e in new.entries] == [e.text for e in log[:4]] and not {e.id for e in new.entries} & {e.id for e in log}
            assert new.entries[3].is_private and new.entries[3].is_outside and new.entries[3].ai == "x"
            talks.branch(new)
            talks.keep([*new.entries, say(True, "By plane")])
            talks.add_session("t", new.id)
            files.finish()
            saved = {talk.id: talk for talk in talks.load()}
            old, now = saved[id], saved[new.id]
            assert [e.id for e in old.entries] == [e.id for e in log] and (old.sessions, old.updated, old.is_branch) == (["s"], first.updated, False)
            assert len(now.entries) == 5 and now.is_branch and now.sessions == ["t"] and talks.current == new.id
        finally:
            files.finish()
            talks.start_new()
    assert reply(go, [first], True) == IN_PRIVATE and reply(go, [], False) == MISSING and reply("go back to when we talked about it and try another way", [first], False) == UNCLEAR
    assert find("budget", [other])[1] == 2

    # What the first one had read counts for the branch, even if the part that shows it was left out.
    mind = brain.Brain(lambda work: None)
    for entry, seen in ((say(True, "Hi"), [False] * 3), (say(False, "x", is_outside=True), [True, False, False]), (say(False, "x", is_secret=True, ai="x"), [False, True, True])):
        mind.reopened([entry])
        assert [mind.marks()[key] for key in ("_saw_window", "_saw_private", "_saw_secret")] == seen, entry
    mind.branched([say(True, "Hi")])
    assert mind.marks() == {**dict.fromkeys(("_saw_window", "_saw_files", "_saw_outside"), True), **dict.fromkeys(("_saw_private", "_saw_secret", "_told_private"), False), "_connections": set(), "_sources": {"talk"}}
    known = {**dict.fromkeys(mind.marks(), False), "_saw_secret": True, "_told_private": True, "_connections": {"notion"}, "_sources": {"web"}}
    mind.branched(log, known)
    assert all(mind.marks()[key] is True for key in known if key not in ("_connections", "_sources")) and mind.marks()["_connections"] == {"notion"} and mind.marks()["_sources"] == {"talk", "web"}


def check_shared(file):
    import quick, takeback, teach, timeline, workspaces
    cases = json.loads(file.read_text("utf-8"))["manner"]
    for words, about in cases["branch"].items():
        assert topic(words) == about, f"{words}: {topic(words)}"
        assert teach.is_taken(wakeword.words(words)) and not (wakeword.halt(words) or quick.commands_in(words) or teach.wish(words) or timeline.wish(words) or workspaces.wish(words) or resume.is_meant(words)
                                                              or takeback.is_meant(words)), f"two meanings: {words}"
    for words in cases["noBranch"]:
        assert topic(words) is None, words

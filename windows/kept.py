"""Decisions and bookmarks: said by the user, kept in chronos, and found again without the AI. The same as Sources/Kept.swift."""
import json, re, uuid
from dataclasses import asdict
from datetime import date, datetime, timedelta
import activity, chronos, memory, privacy, recall, settings, talks, timeline, wakeword


def place(item):
    """Where a bookmark leads: a saved conversation, and the last thing said in it at that time. Or None."""
    try:
        found = json.loads(item.body) if item.kind == "bookmark" else None
        return (str(found["talk"]), str(found["entry"])) if found else None
    except (ValueError, TypeError, KeyError):
        return None


def talk(item):
    where = place(item)
    return where and next((one for one in talks.everything if one.id == where[0]), None)


# Understanding

_CALLED = r"""(?:,? (?:as|and call it|and name it|called|named)[,:]? ["“]?(.+?)["”]?)?"""
_WE = r"(?:we|i)(?:['’]ve| have)?(?: now| just| finally)?"


def understand(raw, said, notes, items, now=None):
    if "?" not in raw and (found := _decision(raw)):
        return timeline.Wish("decide", found)
    if found := (re.fullmatch(rf"bookmark (?:this|it|that|here)(?: (?:conversation|place|spot|chat|point|moment|part))?(?: here)?{_CALLED}", raw, re.I)
                 or re.fullmatch(rf"(?:set|add|make|put|create|save) (?:a|this as a|it as a)(?: new)? bookmark(?: here)?{_CALLED.replace('as|', '')}", raw, re.I)):
        return timeline.Wish("bookmark", memory.clean(found[1] or ""))
    if "bookmark" in said:
        opens, drops = r"(?:open|show|go(?: back)? to|jump(?: back)? to|take me(?: back)? to|return to)(?: me)?", "(?:delete|remove|forget)"
        if re.fullmatch(r"(?:show|list|open|what are)(?: me)? (?:all )?(?:the |my |our )?bookmarks|what bookmarks do (?:i|we) have", said):
            return timeline.Wish("bookmarks") if any(item.kind == "bookmark" for item in items()) else None
        for verb, kind in ((opens, "go"), (drops, "drop bookmark")):
            for pattern in (rf"{verb} (?:the |my )?bookmark(?: called| named| for| about)? (.+)", rf"{verb} (?:the |my )?(.+) bookmark"):
                if found := re.fullmatch(pattern, said):
                    if one := bookmark(found[1], items()):
                        return timeline.Wish(kind, one.name)
                    # Those of a browser are for the AI.
                    is_other = re.search(r"\b(?:bars?|manager|menu|folders?|tabs?|pages?|sites?|safari|chrome|edge|firefox|brave|browser|in)\b", found[1])
                    return None if is_other else timeline.Wish(kind, found[1])
    if not re.search(r"\b(?:decided?|agreed?|decisions?)\b", said):
        return None
    whose = r"(?: (?:on|about|for|with|regarding) (?:the |my |our )?(.+?)(?: project)?)?"
    if found := re.fullmatch(r"(?:delete|remove|forget) (?:the |our |my )?decision(?: (?:on|about|for|to|that) (?:the |my |our )?(.+?))", said):
        return timeline.Wish("drop decision", found[1]) if decisions(found[1], notes(), items()) else None
    span, rest = timeline.take_span(said, now)
    for pattern in (rf"what (?:did|have) (?:we|i) (?:decided?|agreed?){whose}", rf"(?:remind me |tell me )what (?:we|i)(?: have| ve)? (?:decided|agreed){whose}", rf"(?:what (?:are|were|was|is)|show|list|open)(?: me)? (?:all )?(?:the |my |our )?decisions?{whose}"):
        if found := re.fullmatch(pattern, rest):
            one = found[1] and timeline.project_named(found[1], notes())
            about = one.name if one else found[1] or ""
            return timeline.Wish("decided", about, span) if decisions(about, notes(), items(), span) else None  # the notes may know, so the AI gets it
    return None


def _decision(raw):
    """What was decided, from "Remember that we decided to use blue" or "We decided to use blue, note that"."""
    start = rf"(?:remember|(?:make a )?note|keep in mind|write down|note down|save|record)(?: that)?,? (?:{_WE} decided|{_WE.replace('we|i', 'we')} agreed)(?: on| that)?,? (.+)"
    end = (rf"{_WE} (?:decided|agreed)(?: on| that)?,? (.+?)(?:[,.;:]+ ?(?:(?:and|so|please) )*(?:please )?(?:note|remember|keep|save|record|write)(?: that| this| it)(?: down)?"
           r"|(?: and)?(?: please)? note (?:that|this|it)(?: down)?)(?:,? please)?")
    named = r"(?:note|save|keep|record|remember|write down|add) (?:the|this|a|our)(?: new)? decision(?: down)?(?:[:,]| that) (.+)"
    found = next((match for pattern in (start, end, named) if (match := re.fullmatch(pattern, raw, re.I))), None)
    words = timeline.tidy(re.sub(r"^to ", "", found[1], flags=re.I)).strip(" .,;:!") if found else ""
    return words[:1].upper() + words[1:] if len(wakeword.words(words)) > 2 else None


def bookmark(name, items):
    return next((item for item in items if item.kind == "bookmark" and wakeword.words(item.name) == wakeword.words(name)), None)


def decisions(about, notes, items, span=timeline.Span()):
    """Those of a project, or that hold all the words. The latest first."""
    mine = [item for item in items if item.kind == "decision" and span.start <= item.at < span.end]
    if not about:
        return mine
    one, words = timeline.project_named(about, notes), set(recall.words(" ".join(recall.terms(about))))
    return [item for item in mine if one and one.answers_to(item.project) or words and words <= set(recall.words(item.name))]


# Doing it

def change(old, new, heard, what):
    """Changes one thing and puts it in the list of activity with a way back. None, or why it didn't work."""
    problem = chronos.keep(new) if new else None if chronos.delete([old.id]) else "I couldn't delete it."
    if not problem:
        one = new or old
        activity.add(heard, what, one.name, level=2, taking_back=activity.Undo({}, items=[[one.id, old and asdict(old), new and asdict(new)]]))
    return problem


def remove(item, heard):
    return change(item, None, heard, f"Deleted a {item.kind}")


def take_back(changes):
    """Why it could not be done, or None."""
    held, changes = {item.id: item for item in chronos.everything()}, [(id, old and chronos.Item(**old), new and chronos.Item(**new)) for id, old, new in changes]
    if any(held.get(id) != new for id, old, new in changes):
        return "Couldn't undo it, because it has changed since"
    if any(old and old.kind == "bookmark" and not talk(old) for id, old, new in changes):
        return "Couldn't undo it, because its conversation is gone"
    for id, old, new in changes:
        if problem := chronos.keep(old) if old else None if chronos.delete([id]) else "Couldn't undo it":
            return problem
    return None


def forget(ids):
    """A deleted conversation takes its bookmarks along."""
    if gone := [item.id for item in chronos.everything("bookmark") if (place(item) or [None])[0] in ids]:
        chronos.delete(gone)


def _is_private(words, heard, notes):
    return recall.is_sensitive(words) or recall.wants_private(heard) or any(note.is_private and note.is_mentioned(words) for note in notes)


def day(at):
    at = date.fromtimestamp(at)
    return "today" if at == date.today() else "yesterday" if at == date.today() - timedelta(1) else f"{at.day} {at:%B %Y}"


def answer(wish, heard):
    notes, items, about, Reply = memory.everything(), chronos.everything(), wish.about, timeline.Reply
    if wish.kind == "decide":
        if privacy.is_on:
            return Reply("This is a private session, so I can't keep that.")
        mine = timeline.project_in(about, notes)
        if _is_private(about, heard, notes) or mine and mine.is_private:
            if not settings.get("remember"):
                return Reply("That sounds private, and I keep decisions as plain text, so I didn't keep it.", is_private=True)
            note = memory.Note(memory.clean("Decision: " + " ".join(about.split()[:5])), facts=f"We decided: {about}.", sources=["user"], project=mine.name if mine else "", is_private=True)
            return Reply("That sounds private, and I keep decisions as plain text. Shall I make it a private note instead?", is_private=True, offer=note)
        problem = change(None, chronos.Item("decision", about, project=mine.name if mine else ""), heard, "Kept a decision")
        return Reply(problem or f"Noted{f' for {mine.name}' if mine else ''}: {about}.")
    if wish.kind == "decided":
        found, one = decisions(about, notes, items, wish.span), about and timeline.project_named(about, notes)
        if not found:
            return Reply("I have no decision about that.")
        last, hides = found[0], any(_is_private(item.name, "", notes) for item in found)
        if len(found) == 1:
            return Reply(f"Decided {day(last.at)}: {last.name}.", is_private=hides)
        return Reply(f"{len(found)} decisions{f' about {about}' if about else ''}. The latest, {day(last.at)}: {last.name}.", timeline.Look(one.name if one else "", "decision", wish.span), hides)
    if wish.kind == "drop decision":
        found, one = decisions(about, notes, items), timeline.project_named(about, notes)
        if len(found) != 1:
            return Reply(f"I have {len(found)} decisions like that. Delete the right one in the list.", timeline.Look(one.name if one else "", "decision"))
        return Reply(remove(found[0], heard) or f"Deleted the decision: {found[0].name}. You can undo that under Activity.")
    if wish.kind == "bookmark":
        return _mark(about, heard, notes, items)
    if wish.kind == "bookmarks":
        return Reply(f"You have {timeline.count(sum(item.kind == 'bookmark' for item in items), 'bookmark')}.", timeline.Look(kind="bookmark"))
    one = bookmark(about, items)  # "go", "drop bookmark"
    if not one:
        return Reply(f"I have no bookmark called “{about}”. If its conversation was deleted, the bookmark went with it.")
    if wish.kind != "go":
        return Reply(remove(one, heard) or f"Deleted the bookmark “{one.name}”. You can undo that under Activity.")
    return Reply("", go=one) if talk(one) else Reply("The conversation of that bookmark is gone.")


def _mark(name, heard, notes, items):
    Reply = timeline.Reply
    if privacy.is_on:
        return Reply("This is a private session. Nothing of it is kept, so there is nothing to come back to.")
    if not settings.get("saveTalks"):
        return Reply("Saving conversations is switched off in the settings, under Privacy, so a bookmark would lead nowhere.")
    here = next((one for one in talks.everything if one.id == talks.current), None)
    if not here:
        return Reply("There is nothing saved in this conversation yet that I could bookmark.")
    last = here.entries[-1]
    subject = next((entry for entry in reversed(here.entries) if entry.from_user), last)
    wanted = name or memory.clean(timeline.tidy(subject.text))
    hides = _is_private(wanted, "", notes) or not name and (subject.is_secret or subject.is_private or recall.wants_private(subject.text))  # the name is plain text
    now = datetime.now()
    title = f"Conversation of {now.day} {now:%B %H:%M}" if hides or not wanted else wanted
    old, mine = bookmark(title, items), None if hides else timeline.project_in(title, notes) or timeline.project_in(here.title[:300], notes)
    new = chronos.Item("bookmark", title, json.dumps({"talk": here.id, "entry": last.id}), "" if not mine or mine.is_private else mine.name, id=old.id if old else str(uuid.uuid4()))
    problem = change(old, new, "Something private" if hides else heard, "Set a bookmark")
    return Reply(problem or f"Bookmarked as “{title}”{', instead of the old one' if old else ''}{', because the name sounds private' if hides and name else ''}.")


def check():
    import tempfile
    from pathlib import Path
    from unittest import mock
    empty = dict(settings._values, saveTalks=True, remember=True, excludedApps=[])
    with (tempfile.TemporaryDirectory() as folder, mock.patch.object(settings, "folder", Path(folder)), mock.patch.object(settings, "_values", empty), mock.patch.object(memory, "folder", lambda: Path(folder, "none")),
          mock.patch.object(talks, "everything", []), mock.patch.object(talks, "on_change", lambda: None), mock.patch.object(activity, "acts", []), mock.patch.object(activity, "on_change", lambda: None),
          mock.patch.object(activity, "is_checking", True), mock.patch.object(chronos, "on_change", lambda: None), mock.patch.object(chronos, "on_failure", lambda _: None), mock.patch.object(privacy, "is_on", False)):
        try:
            blue = chronos.Item("decision", "Use blue for the podcast", project="Podcast", at=5)
            assert change(None, chronos.Item("decision", " "), "x", "Kept a decision") and not activity.acts
            assert change(None, blue, "x", "Kept a decision") is None and decisions("podcast", [], chronos.everything()) == [blue] == decisions("blue", [], [blue]) and not decisions("green", [], [blue])
            act = activity.acts[-1]
            undo = activity.Undo.load(activity._undo[act.id].dump())  # as after a restart
            assert act.what == "Kept a decision" and remove(blue, "x") is None and not chronos.everything()
            assert undo.run() and take_back([[blue.id, asdict(blue), None]]) is None and chronos.everything() == [blue]  # changed since; and back again
            assert undo.run() is None and not chronos.everything() and chronos.keep(blue) is None
            # A bookmark goes with its conversation, and doesn't come back without it.
            talks.start_new()
            assert answer(timeline.Wish("bookmark"), "Bookmark this").text.startswith("There is nothing")
            said = talks.Entry(True, "How tall is Big Ben?")
            talks.keep([said])
            reply, mark = answer(timeline.Wish("bookmark"), "Bookmark this"), bookmark("how tall is big ben", chronos.everything())
            assert reply.text == "Bookmarked as “How tall is Big Ben?”." and place(mark)[1] == said.id and talk(mark).id == talks.current, reply
            assert "sounds private" in answer(timeline.Wish("bookmark", "My salary"), "x").text and not any("salary" in item.name for item in chronos.everything())
            gone = [one.id for one in talks.everything]
            talks.everything = []
            forget(gone)
            assert not chronos.everything("bookmark") and "gone" in take_back([[mark.id, asdict(mark), None]]) and "no bookmark" in answer(timeline.Wish("go", "x"), "").text
            memory.save(memory.Note("Clinic", facts="Blood test.", is_private=True))
            for words in ("My salary is enough", "Go to the clinic in May"):
                reply = answer(timeline.Wish("decide", words), "x")
                assert reply.offer.is_private and reply.is_private and chronos.everything() == [blue], words
            with mock.patch.object(privacy, "is_on", True):
                assert "private session" in answer(timeline.Wish("decide", "Use red"), "x").text and chronos.everything() == [blue]
        finally:
            import files
            files.finish()
            talks.start_new()
            chronos.close()
            memory.close()

""""Where were we?": what was going on last, what isn't finished, and an offer to go on. Nothing starts again by itself. The same as Sources/Resume.swift."""
import json, re, time
from dataclasses import replace
from datetime import datetime
import memory, moments, summary, talks, teach, timeline, wakeword, workspaces

YES = {"yes", "yeah", "yep", "ok", "okay", "sure", "do it", "go ahead", "yes please", "yes do it", "yes go ahead", "of course", "please do", "yes please do", "open it", "yes open it"}
_MEANT = re.compile(r"(?:remind me |tell me )?where (?:were we|was i|we were|i was|(?:did )?(?:we|i) (?:leave off|left off|stop|stopped)|we left it)(?: last time)?"
                    r"|(?:remind me |tell me )?what (?:(?:was|were) (?:i|we)|(?:i|we) (?:was|were)) (?:just )?(?:working on|doing|in the middle of|up to)(?: (?:last|before|last time|earlier))?")
_GO_ON = re.compile(r"(?:(?:let|let us|let s|i want to|i d like to) )?(?:continue|carry on|go on|keep going|pick up|pick it up|resume|start again)(?: from)? where (?:we|i) (?:left off|left it|stopped|were|was)")


def plain(text):
    """Without the name and polite words."""
    said = re.sub(r"^((please|hey|ok|okay|now|so) )+|( (please|now|again))+$", "", wakeword.remainder(text))
    return re.sub(r"^(can|could|would|will|shall) (you|we) (please )?", "", said)


def is_meant(text):
    return bool(_MEANT.fullmatch(plain(text))) or is_to_continue(text)


def is_to_continue(text):
    """In the middle of a conversation, this one is for the AI."""
    return bool(_GO_ON.fullmatch(plain(text)))


def last(some=None):
    """The last conversation that was about something, from where it began to be. Everyday commands are short, and to know them for sure takes a moment."""
    left = 40  # shortcut: after 40 everyday commands in a row it gives up, more if is_taken gets faster
    for talk in (talks.everything if some is None else some)[:20]:
        entries = [entry for entry in talk.entries if entry.from_user]
        for i, entry in enumerate(entries):
            words = wakeword.words(entry.text)
            if len(words.split()) <= 14:
                if wakeword.remainder(entry.text) in YES:
                    continue
                if not left:
                    return None
                left -= 1
                if teach.is_taken(words) or moments.wish(entry.text):
                    continue
            return replace(talk, entries=entries[i:])
    return None


def topic(talk, notes=None):
    """What is known about it as an event: how it may be named, and the project in it."""
    return next((event for event in timeline.events(None, 0, float("inf"), notes, [], [talk], []) if event.kind == "conversation"), None)


def task(prompt, is_private):
    return topic(talks.Talk("", [talks.Entry(True, prompt, is_secret=is_private)]))


def project(events):
    """The last one that something was done for."""
    return max((event for event in events if event.project and not event.is_private), key=lambda event: event.at, default=None)


def workspace(project, items=None, notes=None):
    """The one that belongs to the project, if there is just one."""
    note = timeline.project_named(project, memory.everything() if notes is None else notes) if project else None
    names = {name.lower() for name in ([note.name, *note.also] if note else [project])}
    found = [item for item in (workspaces.everything() if items is None else items) if names & {item.project.lower(), item.name.lower()}] if project else []
    return found[0] if len(found) == 1 else None


def text(talk, is_here, project, tasks, waiting, now=None):
    """Nothing private is named, because it is said aloud and an AI may read the conversation later."""
    today = datetime.fromtimestamp(now or time.time()).date()
    when = lambda event: summary.spoken(datetime.fromtimestamp(event.at).date(), today)
    name = lambda topic: "something private" if topic.is_private else f"“{topic.text[:78] + '…' if len(topic.text) > 80 else topic.text}”"
    lines, about = [], ""
    if talk:
        about = "" if talk.is_private else talk.project
        whose = f", for {about}" if about else ""
        lines.append(f"We're in the middle of {name(talk)}{whose}." if is_here else f"Last time, {when(talk)}, it was {name(talk)}{whose}.")
    if not about and project:
        lines.append(f"The last project was {project.project}, {when(project)}.")
    if tasks:
        known = [name(one) for one in tasks if not one.is_private][:3]
        if rest := len(tasks) - len(known):
            known.append(f"{rest} more" if known else "something private" if rest == 1 else f"{rest} things")
        lines.append("Not finished yet: " + " and ".join(filter(None, [", ".join(known[:-1]), known[-1]])) + ".")
    if waiting:
        lines.append("One question still waits for your OK." if waiting == 1 else f"{waiting} questions still wait for your OK.")
    return " ".join(lines) or "I don't know of anything we were in the middle of."


def check():
    import chronos
    now = 1_798_455_600  # 28 December 2026, a Monday
    talk = lambda *texts, is_secret=False: talks.Talk("x", [talks.Entry(True, one, is_secret=is_secret) for one in texts], now - 3 * 86400)
    assert last([talk("Where were we?", "yes"), talk("pause the music", "Plan the podcast episode")]).title == "Plan the podcast episode" and last([talk("undo all of that")]) is None
    notes = [memory.Note("Podcast", ["The show"], kind="project"), memory.Note("Clinic", kind="project", is_private=True)]
    open_, hidden, secret = topic(talk("Plan the podcast episode"), notes), topic(talk("Call the clinic"), notes), topic(talk("Something", is_secret=True), notes)
    assert open_.project == "Podcast" and not open_.is_private and hidden.is_private and secret.is_private
    said = lambda talk, is_here=False, project=None, tasks=(), waiting=0: text(talk, is_here, project, tasks, waiting, now)
    assert said(open_) == "Last time, on Friday, it was “Plan the podcast episode”, for Podcast.", said(open_)
    assert said(hidden, True, open_, [hidden, open_], 2) == "We're in the middle of something private. The last project was Podcast, on Friday. Not finished yet: “Plan the podcast episode” and 1 more. 2 questions still wait for your OK."
    assert said(None, tasks=[hidden], waiting=1) == "Not finished yet: something private. One question still waits for your OK." and said(None) == "I don't know of anything we were in the middle of."
    assert project([hidden, open_]).project == "Podcast" and project([hidden]) is None
    item = lambda name, project="": chronos.Item("workspace", name, project=project)
    mine, named = item("Studio", "Podcast"), item("The show")
    assert workspace("Podcast", [mine], notes) == mine and workspace("Podcast", [named], notes) == named and workspace("Podcast", [mine, named], notes) is None and workspace("", [item("Other")], notes) is None


def check_shared(file):
    """The same sentences hold both systems to the same understanding."""
    cases = json.loads(file.read_text("utf-8"))["resume"]
    for words in cases["yes"]:
        assert is_meant(words) and not is_to_continue(words) and teach.is_taken(wakeword.words(words)), words
    for words in cases["go"]:
        assert is_meant(words) and is_to_continue(words), words
    for words in cases["no"]:
        assert not is_meant(words), words

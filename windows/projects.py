"""One place for each project, put together when somebody looks: from its notes, the timeline and the workspaces. Nothing is stored for it.
Private notes and excluded apps stay out of it. The same as Sources/Projects.swift; both have to pass "overview" in tests/interface.json."""
import json, re, time
from dataclasses import dataclass, field
from pathlib import Path
from unittest import mock
import chronos, guard, memory, recall, timeline, wakeword, workspaces


@dataclass
class About:
    name: str
    facts: str = ""
    latest: timeline.Event | None = None
    workspaces: list = field(default_factory=list)
    places: list = field(default_factory=list)


def _is_open(words):
    return not timeline.names_excluded(words) and not recall.is_sensitive(words) and not recall.wants_private(words)


def is_shown(event):
    return not event.is_private and not timeline.names_excluded(event.text)


def everything(notes, acts=None, conversations=None, items=None):
    """The one with the latest news first."""
    shown = [one for one in timeline.projects(notes) if not one.is_private and _is_open(one.name)]
    if not shown:
        return []
    items = chronos.everything() if items is None else items
    events = [one for one in timeline.events(None, 0, float("inf"), notes, acts, conversations, items) if is_shown(one)]
    known, found = [note for note in notes if not note.is_private], []
    for one in shown:
        names = {wakeword.words(name) for name in (one.name, *one.also)}
        mine = [item for item in items if item.kind == "workspace" and wakeword.words(item.project) in names and _is_open(item.name)]
        folders = [folder for item in mine for folder in (workspaces.content(item) or {}).get("folders", ())]
        places = sorted(place for place in {*timeline.Scope(one, known).places, *folders} if not timeline.names_excluded(place))
        found.append(About(one.name, timeline.tidy(one.facts) if _is_open(one.facts) else "", next((event for event in events if event.project == one.name), None), mine, places))
    return sorted(sorted(found, key=lambda one: one.name), key=lambda one: one.latest.at if one.latest else 0, reverse=True)


def wish(said, notes):
    """"Show me my projects", "show me the podcast project". Only for those that aren't private; everything else is for the AI."""
    if "project" not in said:
        return None
    if re.fullmatch(r"(?:show|list)(?: me)? (?:all )?(?:of )?(?:the |my |our )?projects|(?:what|which) projects do (?:i|we) have", said):
        return timeline.Wish("project") if any(not one.is_private and _is_open(one.name) for one in timeline.projects(notes())) else None
    found = re.fullmatch(r"show(?: me)? (?:the |my |our )?(.+) project", said)
    one = found and timeline.project_named(found[1], notes())
    return timeline.Wish("project", one.name) if one and not one.is_private and _is_open(one.name) else None


def reply(wish, notes=None):
    look = timeline.Look(wish.about, is_project=True)
    if wish.about:
        return timeline.Reply(f"Here is all I have about {wish.about}.", look)
    names = sorted(one.name for one in timeline.projects(memory.everything() if notes is None else notes) if not one.is_private and _is_open(one.name))
    return timeline.Reply(f"You have one project: {names[0]}." if len(names) == 1 else f"You have {len(names)} projects: {workspaces.listed(names)}.", look)


def check():
    now = time.time()
    notes = [memory.Note("Podcast", facts="A show about tea.", kind="project", created=1), memory.Note("Garden", facts="Roses.", kind="project", created=2),
             memory.Note("Clinic", facts="x", kind="project", created=3, is_private=True), memory.Note("Visits", facts="The visits are in C:\\Secret", project="Podcast", created=4, is_private=True)]
    items = [chronos.Item("workspace", "Studio", project="podcast", at=1), chronos.Item("decision", "Use blue", project="Podcast", at=now)]
    with mock.patch.object(timeline, "places", lambda words: ["C:\\Secret"] if "Secret" in words else []):
        found = everything(notes, [], [], items)
    assert [one.name for one in found] == ["Podcast", "Garden"] and found[0].latest.text == "Use blue" and found[0].facts == "A show about tea.", found
    assert [one.name for one in found[0].workspaces] == ["Studio"] and not found[0].places  # the only one is in a private note


def check_shared(file):
    cases = json.loads(Path(file).read_text(encoding="utf-8"))["overview"]
    known = [memory.Note(name, kind="project") for name in cases["projects"]] + [memory.Note("Clinic", kind="project", is_private=True)]
    find = lambda words, known=known: timeline.wish(words, lambda: known, lambda: [], lambda name: [])
    for said, about in cases["said"]:
        assert find(said) == timeline.Wish("project", about), said
    for said in cases["other"]:
        assert not (one := find(said)) or one.kind != "project", said
    assert find("Show me my projects", []) is None
    assert find("Show me my projects", [memory.Note("My therapy", kind="project")]) is None
    said = reply(timeline.Wish("project"), known)
    assert said.look == timeline.Look(is_project=True) and "Clinic" not in said.text

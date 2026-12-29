"""Ctrl+K: type to find a page, a setting, a skill, a workspace, a saved conversation or a command. Enter does it the way a click or a sentence does,
so every question stays. What was typed is only searched, never asked. Nothing here allows or deletes anything. The same as Sources/Palette.swift."""
import json, re, unicodedata
from dataclasses import dataclass
import timeline

# MainWindow._go opens them by their name.
PAGES = [("Orb", "home start talk"), ("Activity", "history undo what it did"), ("Skills", "workspaces routines automation"),
    ("Memory", "notes map timeline projects"), ("Conversation", "chat messages"), ("Settings", "options preferences")]
# The name of the row, its page in the settings, and other words for it.
SETTINGS = [
    ("Name", "Voice", "assistant rename"), ("Calls you", "Voice", "my name"), ("Start at login", "Voice", "automatically open"),
    ("Look for updates", "Voice", "version new"), ("Mode", "Voice", "eco balanced performance battery"),
    ("Manner", "Voice", "tone personality style"), ("Answers", "Voice", "liking preferences shorter longer units"), ("Voice", "Voice", "speaker sound"), ("Pace", "Voice", "speed faster slower"),
    ("Pronunciation", "Voice", "say words"), ("Size", "Orb", "orb bigger smaller"), ("Colour", "Orb", "orb color look"),
    ("Position", "Orb", "orb place move"), ("Appearance", "Orb", "theme dark light system look"), ("Which AI", "AI", "status claude chatgpt ollama local provider sign in"),
    ("Thinking", "AI", "effort deep quick"), ("If it can't answer", "AI", "backup other"), ("Compare your AIs", "AI", "test"),
    ("Read my calendar", "AI", "events"), ("Read my email", "AI", "mail inbox"), ("Remember things", "AI", "memory notes"),
    ("Keep private things here", "AI", "local"), ("Remind me of dates", "AI", "reminders due deadlines"), ("Wake word", "Listening", "name call hey"),
    ("Microphone", "Listening", "input hear"), ("Silent mode", "Listening", "text quiet mute"),
    ("Speak up by itself", "Listening", "proactive suggestions"), ("Quiet hours", "Listening", "night do not disturb"),
    ("Keep talking", "Listening", "conversation follow up"), ("Advanced", "Listening", "silence wait hold key"),
    ("Stop everything", "Listening", "shortcut cancel"), ("Shortcut to find things", "Listening", "hotkey global keyboard"),
    ("Notifications", "Listening", "alerts banner"), ("Connections", "Connections", "servers tools extensions mcp"),
    ("Private session", "Privacy", "incognito"), ("Save conversations", "Privacy", "keep history"), ("Excluded apps", "Privacy", "block hide"), ("Back up everything", "Privacy", "backup export"), ("Restore a backup", "Privacy", "import"),
]
# Sentences that the app understands by itself.
SENTENCES = [("Brief me", "briefing morning day"), ("What did I do today?", "summary recap"), ("What is due soon?", "deadlines dates"),
    ("Where did we leave off?", "continue resume last"),
    ("Show me around", "tour help try new"), ("Check yourself", "help not working broken trouble microphone")]


@dataclass
class Item:
    kind: str  # Page, Command, Setting, Skill, Workspace or Conversation
    title: str
    also: str  # other words for it
    go: tuple  # what to do, and with what

    @property
    def place(self):
        return f"Setting · {self.go[1]}" if self.go[0] == "setting" else self.kind


def items(skills, places, talks, is_private, is_silent, loses_talk, excluded=timeline.names_excluded):
    """What there is to find now. In a private session no conversations, and never one whose first words were private."""
    found = [Item("Page", title, also, ("page", title)) for title, also in PAGES]
    if not loses_talk:  # otherwise what is on screen would be gone, and that needs its own button
        found.append(Item("Command", "New conversation", "start fresh chat", ("new",)))
        if not is_private:
            found.append(Item("Command", "Start a private session", "incognito", ("private",)))
    found.append(Item("Command", "Leave silent mode" if is_silent else "Turn on silent mode", "quiet mute voice text", ("silent", not is_silent)))
    found.append(Item("Command", "Stop everything", "cancel halt quit", ("say", "Stop everything")))
    found += [Item("Command", title, also, ("say", title)) for title, also in SENTENCES]
    found += [Item("Skill", line(one.skill.name), "run", ("skill", one.id)) if one.is_ready else Item("Skill", line(one.skill.name), "", ("page", "Skills")) for one in skills if not excluded(one.skill.name)]
    found += [Item("Workspace", line(name), "open setup", ("say", f"open my {name} setup")) for name in places if not excluded(name)]
    found += [Item("Setting", title, f"{also} {page}", ("setting", page, title)) for title, page, also in SETTINGS]
    for talk in () if is_private or loses_talk else talks:
        first = next((e for e in talk.entries if e.from_user), talk.entries[0] if talk.entries else None)
        if first and not (first.is_private or first.is_secret or excluded(first.text)) and (title := line(first.text)):
            found.append(Item("Conversation", title, "", ("talk", talk.id)))
    return found


def find(words, among):
    """Those that have a word beginning with each of the typed ones. First where the title begins that way, then where all are in the title."""
    wanted = _words(words)
    if not wanted:
        return [] if words.strip() else [item for item in among if item.kind in ("Page", "Command")]

    def rank(item):
        title = _words(item.title)
        fits = lambda some: all(any(one.startswith(word) for one in some) for word in wanted)
        if not fits(title + _words(item.also)):
            return None
        return 0 if " ".join(title).startswith(" ".join(wanted)) else 1 if fits(title) else 2
    ranked = [(item, rank(item)) for item in among]
    return [item for place in range(3) for item, at in ranked if at == place][:40]


def _words(words):
    plain = unicodedata.normalize("NFD", re.sub("['’]", "", words).lower())
    return re.findall(r"[^\W_]+", "".join(c for c in plain if not unicodedata.combining(c)))


def line(words):
    """One line without signs that could turn it around."""
    return " ".join("".join(" " if unicodedata.category(c) in ("Cc", "Cf") else c for c in words).split())[:80]


def check_shared(file):
    import helping, moments, quick, resume, wakeword
    from forge import Kept
    from skill import Skill, Step
    from talks import Entry, Talk
    cases = json.loads(file.read_text("utf-8"))["reach"]
    assert set(cases["pages"]) <= {title for title, _ in PAGES}
    assert {tuple(one) for one in cases["settings"]} <= {(title, page) for title, page, _ in SETTINGS}
    assert [title for title, _ in SENTENCES] == cases["sentences"]
    for words in [*cases["sentences"], "Stop everything"]:
        assert moments.wish(words) or helping.wish(words) or resume.is_meant(words) or wakeword.halt(words) or quick.commands_in(words, "Eris", [], {}), f"for the AI: {words}"
    some = [Item("Setting", title, also, ("new",)) for title, also in cases["items"]]
    for one in cases["find"]:
        assert [item.title for item in find(one["type"], some)] == one["titles"], one
    for raw, clean in cases["line"].items():
        assert line(raw) == clean, raw

    opened, closed = Talk("a", [Entry(True, "Plan the\ntrip")]), Talk("b", [Entry(True, "My results", is_secret=True)])
    kept = Kept(Skill("Movie time", [Step("do", "x")]), None, True, "you", 0.0, 0.0)

    def everything(is_private=False, loses_talk=False):
        return items([kept], ["podcast"], [opened, closed], is_private, False, loses_talk)
    assert [item.title for item in everything() if item.kind == "Conversation"] == ["Plan the trip"]
    assert not any(item.kind == "Conversation" or item.go == ("private",) for item in everything(is_private=True))
    assert next(item for item in everything() if item.kind == "Skill").go == ("page", "Skills")  # one that isn't approved doesn't run
    assert not any(item.go in (("new",), ("private",)) or item.kind == "Conversation" for item in everything(loses_talk=True))  # nothing is lost by pressing Enter
    assert not {item.kind for item in items([kept], ["podcast"], [opened, closed], False, False, False, lambda words: True)} & {"Skill", "Workspace", "Conversation"}  # excluded apps are not named

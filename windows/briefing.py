""""Brief me", put together by rules from what the user lets Eris read. No AI is asked. The same as Sources/Briefing.swift."""
import json, re, threading
from dataclasses import dataclass
from datetime import datetime, time, timedelta
import diary, forge, log, memory, moments, privacy, settings

CLOSED = "I don't look in your calendar, because that is switched off."


@dataclass
class Event:
    title: str
    start: datetime
    end: datetime
    is_all_day: bool = False
    place: str = ""


def is_wanted(now=None):
    now = now or datetime.now()
    return moments.level() != "off" and not moments.is_off("briefing", now) and not privacy.is_on and settings.get("briefedOn") != moments.day(now)


# Looking

def closed():
    """Why the calendar stays closed, or None if it may be read."""
    if not settings.get("readCalendar"):
        return CLOSED
    return "I don't look in your calendar, because Outlook is on your list of excluded apps." if privacy.excluded("outlook") else None


def events(first, last, is_asked=False):
    """From one day to another, that one included. (the events, None) or (None, why not). Slow. Unasked it never opens Outlook. Without what was cancelled or turned down."""
    found, problem = diary.of_days(first, last, is_asked)
    if problem:
        return None, "I couldn't look in your calendar: that needs the classic Outlook app." + ("" if is_asked else " It has to be open for that.")
    return [Event(one["title"], datetime.fromisoformat(one["start"]), datetime.fromisoformat(one["end"]), one["allDay"], one["place"]) for one in found], None


def look(first, last, done, post):
    """Unasked. Calls done(events or None, why not) on the main thread."""
    def work():
        try:
            found = events(first, last)
        except Exception as problem:  # the next look may work
            log.add("the calendar was not read", problem)
            found = None, "I couldn't look in your calendar."
        post(lambda: done(*found))
    threading.Thread(target=work, daemon=True).start()


def gather(now, is_asked, done, post):
    """Calls done(events or None, why not, unread mail or None) on the main thread."""
    why = closed()
    counts = settings.get("briefMail") and settings.get("readMail") and not privacy.excluded("outlook")

    def work():
        found, reason, mail = None, why, None
        try:
            if not why:
                found, reason = events(now.date(), now.date(), is_asked)
            mail = diary.unread(is_asked) if counts else None
        except Exception as problem:  # the user is waiting for an answer
            log.add("the calendar or email was not read", problem)
            reason = reason or "I couldn't look in your calendar."
        post(lambda: done(found, reason, mail))
    threading.Thread(target=work, daemon=True).start()


def planned(now):
    """The skills that start later today."""
    found = [(at, one.skill.name) for one in forge.everything() if one.is_ready and one.skill.schedule and not one.skill.schedule.every
             and (at := one.skill.schedule.next(now, now)) and at.date() == now.date()]
    return [f"“{name}” at {at:%H:%M}" for at, name in sorted(found)]


# Saying

def flat(text):
    """Other people write invitations, so it is one short line, and an address isn't read out."""
    text = re.sub("[“”]", "'", " ".join(memory.shown(text).split()))
    return "online" if "://" in text else text[:78] + "…" if len(text) > 80 else text


def named(event):
    return f"“{flat(event.title) or 'Untitled'}”"


def of(now, name, events, closed, due, planned, mail, open_):
    """(all of it, what is said aloud). The second only counts, for when nobody asked and others may listen."""
    today = datetime.combine(now.date(), time())
    end = today + timedelta(days=1)
    hello = f"Good {'morning' if 4 <= now.hour < 12 else 'afternoon' if 12 <= now.hour < 18 else 'evening'}{', ' + name if name else ''}."
    is_whole = lambda one: one.is_all_day or one.start <= today and one.end >= end
    left = sorted((one for one in events or [] if one.end > now and one.start < end), key=lambda one: (not is_whole(one), one.start, one.title))
    lines = [("all day" if is_whole(one) else f"until {one.end:%H:%M}" if one.start <= now else f"{one.start:%H:%M}") + f" {named(one)}" + (f", {flat(one.place)}" if flat(one.place) else "")
             for one in left[:8]] + ([f"and {len(left) - 8} more"] if len(left) > 8 else [])
    emails = None if mail is None else ("at least " if mail >= 30 else "") + f"{mail or 'no'} unread email{'' if mail == 1 else 's'}"
    text = [hello, f"It's {moments.DAYS[now.weekday()]}, {now.day} {moments.MONTHS[now.month - 1]}.",
            closed if events is None else f"In your calendar: {'; '.join(lines)}." if left else "Nothing more is in your calendar today.",
            due, f"Planned for today: {', '.join(planned[:5])}." if planned else "", f"You have {emails}." if emails else "", open_]
    counts = [f"{len(left)} event{'' if len(left) == 1 else 's'} today" if left else "", "something that is due soon" if due else "",
              f"{len(planned)} skill{' that starts' if len(planned) == 1 else 's that start'} later" if planned else "", emails if mail else ""]
    counts = [one for one in counts if one]
    some = " and ".join(filter(None, [", ".join(counts[:-1]), counts[-1]])) if counts else ""
    return " ".join(filter(None, text)), f"{hello} You have {some}. Say “brief me” to hear all of it." if some else f"{hello} I know of nothing that is planned today."


def example(parts):
    """An event as the shared cases write it."""
    return Event(parts[0], datetime.fromisoformat(parts[1]), datetime.fromisoformat(parts[2]), bool(parts[3]), parts[4])


def check():
    """Made-up events only: nothing here opens the real Outlook."""
    from unittest import mock
    now = datetime(2027, 1, 4, 8)
    with mock.patch.dict(settings._values, proactive="important", briefMorning=True, briefedOn="2027-01-03", notNow={}, readCalendar=False), mock.patch.object(privacy, "is_on", False):
        assert is_wanted(now) and not is_wanted(now - timedelta(hours=5))  # the night still belongs to the day before
        settings._values["proactive"] = "off"
        assert not is_wanted(now) and closed() == CLOSED
        settings._values["readCalendar"] = True
        found = [{"title": "A", "start": "2027-01-04T09:00:00", "end": "2027-01-04T10:00:00", "allDay": False, "place": "", "calendar": "x"}]
        with mock.patch.object(diary, "_outlook", lambda script, **given: (found, None)):
            assert events(now.date(), now.date())[0] == [Event("A", datetime(2027, 1, 4, 9), datetime(2027, 1, 4, 10))]
        with mock.patch.object(diary, "_outlook", lambda script, **given: ([{"isRead": True}, {"isRead": False}], None)):
            assert diary.unread(False) == 1


def check_shared(file):
    for one in json.loads(file.read_text("utf-8"))["briefings"]:
        some = one["events"] and [example(parts) for parts in one["events"]]
        said = of(datetime.fromisoformat(one["now"]), one["name"], some, CLOSED, one["due"], one["planned"], one["mail"], one["open"])
        assert said == (one["text"], one["aloud"]), said

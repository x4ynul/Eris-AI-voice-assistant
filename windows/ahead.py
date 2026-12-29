"""What Eris may say before an event, and the suggestion that a skill could start by itself. The same as Sources/Ahead.swift."""
import json, math
from datetime import datetime, time, timedelta
import activity, briefing, moments, settings, skill, teach
from moments import Remark

_BEFORE = timedelta(minutes=10)


def is_wanted():
    return moments.level() != "off" and "meeting" not in settings.get("mutedKinds") and not briefing.closed()


def starting(events, now):
    return [one for one in events if not one.is_all_day and now < one.start <= now + _BEFORE]


def next_start(events, now):
    return min((one.start - _BEFORE for one in events if not one.is_all_day and one.start - _BEFORE > now), default=None)


def remark(event):
    """Without "in ten minutes", because it may wait until the screen is unlocked."""
    place = briefing.flat(event.place)
    return Remark("meeting", f"{briefing.named(event)} starts at {event.start:%H:%M}." + (" It is online." if place == "online" else f" {place}." if place else ""),
                  f"Something in your calendar starts at {event.start:%H:%M}.", event.start, is_private=True)


class Calendar:
    """What comes up. Outlook doesn't say when something changed, so it is read once a day, when Eris is used, and once more right before an event is told."""
    def __init__(self, tell, post):
        self.tell, self.post = tell, post
        self.events, self.told, self.is_reading = [], set(), False
        self.read_at = datetime.min

    def tick(self, now=None):
        """Called every second."""
        now = now or datetime.now()
        if not is_wanted():
            self.events, self.read_at = [], datetime.min
            return
        due = [one for one in starting(self.events, now) if (one.start, one.title) not in self.told]
        if self.read_at.date() != now.date() or due and now - self.read_at > timedelta(minutes=2):
            return self.read(now)
        if not self.is_reading:
            for one in due:
                self.told.add((one.start, one.title))
                self.tell(remark(one))

    def used(self):
        """The user is there, so Outlook may be open now."""
        if is_wanted() and datetime.now() - self.read_at > timedelta(minutes=30):
            self.read(datetime.now())

    def read(self, now):
        if self.is_reading:
            return
        if self.read_at.date() != now.date():
            activity.add("What is coming up", "Looked in your calendar", "To tell you before an event", level=3)
        self.is_reading, self.read_at = True, now

        def done(found, *_):
            self.is_reading = False
            if found is not None:
                self.events = found
        briefing.look(now.date(), now.date() + timedelta(days=1), done, self.post)


def routine(starts, now):
    """From when a skill was started: at about the time of the last start, on three days within two weeks."""
    minute = lambda at: at.hour * 60 + at.minute
    near = [at for at in starts if at > now - timedelta(days=14) and abs(minute(at) - minute(now)) <= 20]
    if len({at.date() for at in near}) < 3:
        return None
    middle = min(math.floor(sum(map(minute, near)) / len(near) / 5 + 0.5) * 5, 1435)
    return skill.Schedule(f"{middle // 60:02}:{middle % 60:02}", [] if any(at.weekday() > 4 for at in near) else [1, 2, 3, 4, 5])


def suggestion(one, schedule):
    """None if the sentence it suggests wouldn't work, for example because of the name."""
    sentence = f"{schedule.words}, run {one.name}"
    wish = teach.wish(sentence)
    if not wish or wish[0] != "learn" or wish[1].id != one.id or wish[1].schedule != schedule:
        return None
    return f"You've started “{one.name}” at about {schedule.time} on three days. Say “{sentence}”, and it starts by itself."


def check():
    from unittest import mock
    now, told, looked = datetime(2027, 1, 4, 13, 49), [], []
    dentist = briefing.Event("Dentist", datetime(2027, 1, 4, 14), datetime(2027, 1, 4, 15))
    with mock.patch.dict(settings._values, proactive="important", mutedKinds=[], readCalendar=True), mock.patch.object(briefing, "closed", lambda: None), mock.patch.object(activity, "add", lambda *a, **k: None), \
            mock.patch.object(briefing, "look", lambda first, last, done, post: (looked.append(first), done([dentist]))):
        calendar = Calendar(told.append, None)
        calendar.tick(now)
        calendar.tick(now + timedelta(seconds=1))
        assert len(looked) == 1 and not told
        for seconds in (180, 181, 182):
            calendar.tick(now + timedelta(seconds=seconds))
        assert len(looked) == 2 and [one.text for one in told] == ["“Dentist” starts at 14:00."]  # read again first, and told once
        settings._values["mutedKinds"] = ["meeting"]
        calendar.tick(now)
        assert not calendar.events


def check_shared(file):
    import forge
    from unittest import mock
    cases = json.loads(file.read_text("utf-8"))
    events = [briefing.example(parts) for parts in cases["meetings"]["events"]]
    for at, text, then in cases["meetings"]["cases"]:
        now = datetime.fromisoformat(at)
        said = [remark(one) for one in starting(events, now)]
        assert [one.text for one in said] == ([text] if text else []) and next_start(events, now) == (datetime.fromisoformat(then) if then else None), (at, said)
        assert all(one.is_private and "Dentist" not in one.aloud for one in said)
    for starts, wanted in cases["routines"]:
        starts = [datetime.fromisoformat(at) for at in starts]
        found = routine(starts, starts[-1])
        assert (found and f"{'weekday' if found.days else 'day'} {found.time}" or "") == wanted, (starts, found)
    one = skill.Skill("Water the plants", [skill.Step("say", "Water")])
    kept = forge.Kept(one, one.body, True, "you", 0.0, 0.0)
    with mock.patch.object(forge, "everything", lambda: [kept]):
        assert suggestion(one, skill.Schedule("08:00", [1, 2, 3, 4, 5])) == "You've started “Water the plants” at about 08:00 on three days. Say “every weekday at 08:00, run Water the plants”, and it starts by itself."
    with mock.patch.object(forge, "everything", lambda: []):
        assert suggestion(one, skill.Schedule("08:00")) is None

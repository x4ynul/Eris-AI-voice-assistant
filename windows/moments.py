"""What Eris says without being asked, and the one place that decides whether it may be said now. No AI is asked for any of it. The same as Sources/Moments.swift."""
import json, re, sys, time
from dataclasses import dataclass, field
from datetime import datetime, timedelta
import privacy, settings, wakeword

LEVELS = ("off", "important", "more")
IDEAS = {"habit": "off", "meeting": "important", "briefing": "important", "routine": "more"}  # Eris's own, and the level each needs. The habit has a switch of its own, which is older
KINDS = ("timer", "reminder", "schedule", "trouble", *IDEAS)  # the first four the user set, or has to know
_SWITCHES = {"reminder": "remindDeadlines", "habit": "suggestSkills", "briefing": "briefMorning"}

DAYS = "Monday Tuesday Wednesday Thursday Friday Saturday Sunday".split()  # whatever language Windows speaks
MONTHS = "January February March April May June July August September October November December".split()


@dataclass
class Remark:
    kind: str
    text: str
    aloud: str = ""  # without what is private
    until: datetime = datetime.max  # then it is of no use any more
    is_private: bool = False  # it holds something from the calendar, so it is never saved
    is_logged: bool = field(default=False, kw_only=True)

    def __post_init__(self):
        self.aloud = self.aloud or self.text


# Deciding

def can_stop(kind):
    return kind in IDEAS or kind == "reminder"


def verdict(kind, level, is_off, now):
    """All of the rules. "say" aloud, "show" only on the screen, "wait" for later, or "no". is_off: the user switched this kind off, or said "not now" today.
    now holds what is going on: quiet, silent, private, call, locked, recent."""
    if kind == "timer":
        return "say"
    if is_off and can_stop(kind) or LEVELS.index(level) < LEVELS.index(IDEAS.get(kind, "off")):
        return "no"
    if "locked" in now or "private" in now and kind in IDEAS:
        return "wait"
    is_blocked = bool(now & {"quiet", "call", "private"})
    if kind in IDEAS and (is_blocked or "recent" in now):
        return "show" if kind == "meeting" else "wait"  # a meeting doesn't wait
    return "show" if is_blocked or "silent" in now else "say"


def level():
    return settings.get("proactive") if settings.get("proactive") in LEVELS else "off"


def decide(kind, now):
    return verdict(kind, level(), is_off(kind), now)


def is_off(kind, now=None):
    if settings.get("notNow").get(kind) == day(now or datetime.now()):
        return True
    return not settings.get(_SWITCHES[kind]) if kind in _SWITCHES else kind in settings.get("mutedKinds")


def turn(kind, on):
    if kind in _SWITCHES:
        settings.put(_SWITCHES[kind], on)
    else:
        settings.put("mutedKinds", [one for one in settings.get("mutedKinds") if one != kind] + ([] if on else [kind]))


def not_now(kind):
    today = day(datetime.now())
    settings.put("notNow", {**{one: at for one, at in settings.get("notNow").items() if at == today}, kind: today})


def day(now):
    """It ends at four in the morning."""
    return f"{now - timedelta(hours=4):%Y-%m-%d}"


_WHY = {
    "timer": "Because you set that timer.",
    "schedule": "Because it belongs to a skill that starts by itself. You can switch it off under Skills.",
    "trouble": "Because something didn't work, and you should know.",
    "reminder": "Because “Remind me of dates” is on, and my memory has a date for this.",
    "habit": "Because you asked for the same thing three times, and “Suggest skills” is on.",
    "meeting": "Because it is in your calendar, and you let me speak up before an event.",
    "briefing": "Because you wanted a briefing when you first use me in a day.",
    "routine": "Because you started that skill at about the same time on three days, and you let me make suggestions.",
}


def why(kind):
    return _WHY[kind] + (" Say “don't tell me that again” to switch it off, or “not now” for today." if can_stop(kind) else "")


# What is going on

last = None  # the last remark and the entry it stands in, as long as nothing else was said
said_at = None  # when it last had an idea of its own


def look():
    """Checks put their own here, so that they never look at the real PC."""
    found = {"quiet": is_quiet(datetime.now()), "silent": settings.get("silentMode"), "private": privacy.is_on, "call": _is_recording(), "locked": _is_locked(),
             "recent": said_at is not None and time.monotonic() - said_at < 1800}
    return {name for name, is_so in found.items() if is_so}


def is_blocked():
    """Nothing is said aloud unasked."""
    return bool(look() & {"quiet", "private", "call", "locked"})


def _is_recording():
    """Whether another app uses the microphone, such as a call. Windows keeps a list of that for its settings."""
    if sys.platform != "win32":
        return False
    import winreg
    own = {path.lower().replace("\\", "#") for path in (sys.executable, getattr(sys, "_base_executable", "")) if path}

    def uses(path):
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, path) as key:
                names = [winreg.EnumKey(key, i) for i in range(winreg.QueryInfoKey(key)[0])]
                try:
                    if winreg.QueryValueEx(key, "LastUsedTimeStart")[0] and not winreg.QueryValueEx(key, "LastUsedTimeStop")[0]:
                        return True
                except OSError:
                    pass  # a folder of apps, or one that never used it
        except OSError:
            return False
        return any(uses(f"{path}\\{name}") for name in names if name.lower() not in own)
    return uses(r"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone")


def _is_locked():
    if sys.platform != "win32":
        return False
    import ctypes
    user = ctypes.windll.user32
    user.OpenInputDesktop.restype = ctypes.c_void_p
    desk = user.OpenInputDesktop(0, False, 0x0100)  # not given while the screen is locked
    if desk:
        user.CloseDesktop(ctypes.c_void_p(desk))
    return not desk


def minutes(time):
    match = re.fullmatch(r"([01][0-9]|2[0-3]):([0-5][0-9])", time)
    return int(match[1]) * 60 + int(match[2]) if match else None


def is_quiet(now, begin=None, end=None):
    begin, end = minutes(settings.get("quietFrom") if begin is None else begin), minutes(settings.get("quietTo") if end is None else end)
    if begin is None or end is None:
        return False
    at = now.hour * 60 + now.minute
    return begin <= at < end if begin <= end else at >= begin or at < end


# Understanding

_BRIEF = r"(?:morning |daily )?briefing(?: for today| today)?"
_MINE = r"(?:my |the |your )?quiet hours"
_TIME = r"(?:([0-9]{1,2})(?: ([0-9]{2}))?(?: ?(am|pm|a m|p m))?(?: o clock)?|(noon|midnight))"
_SPAN = rf"{_TIME} (?:to|until|till|and) {_TIME}(?: every (?:day|night))?"
_AFTER = [
    (r"why (?:do|did|are|were) you (?:tell|telling|say|saying|remind|reminding|show|showing)(?: me)?(?: of| about)? (?:this|that|it)|why (?:do|did|am) i (?:hear|hearing|see|seeing|get|getting) (?:this|that)", ("why",)),
    (r"not now|not today|not right now|later|maybe later", ("not now",)),
    (r"(?:don ?t|do not|never|stop) (?:tell|telling|remind|reminding|say|saying|show|showing)(?: me)?(?: of| about)? (?:this|that|it|these|those)(?: things)?(?: again| any ?more)?|no more of (?:this|that|these|those)", ("stop",)),
]
_ALWAYS = [
    (rf"(?:good morning )?brief me(?: (?:on|about|for) (?:my day|the day|today))?|(?:give|read|tell|show) me (?:my|the|a|today) {_BRIEF}|what(?: is)? (?:my|the|today) {_BRIEF}|(?:my|today) {_BRIEF}|(?:start|do|read) my {_BRIEF}", ("brief",)),
    (rf"(?:turn|switch) off {_MINE}|(?:turn|switch) {_MINE} off|(?:no more|stop|end|cancel|delete|remove) {_MINE}", ("quiet off",)),
    (r"when (?:are|do) (?:my|your) quiet hours(?: start| begin| end)?|what are (?:my|your) quiet hours|do (?:i|you) have quiet hours", ("quiet when",)),
    (rf"(?:turn|switch) on {_MINE}|(?:turn|switch) {_MINE} on", ("quiet", "22:00", "07:00")),
    (r"(?:don ?t|do not|never) (?:speak|talk|speak up|say anything|tell me anything) by yourself|only (?:speak|talk)(?: to me)? when (?:i ask|i ask you|asked)|(?:don ?t|do not) be proactive|stop being proactive", ("level", "off")),
    (r"be proactive", ("level", "important")),
    (r"be more proactive", ("level", "more")),
]
_QUIET = [rf"(?:(?:set|change|make|start|use) )?{_MINE} (?:are |to )?(?:from |between )?{_SPAN}", rf"be quiet (?:from|between) {_SPAN}"]


def wish(text, is_after=False):
    """("brief",), ("quiet", with two times), ("quiet off",), ("quiet when",) or ("level", with one). After a remark also ("why",), ("not now",) and ("stop",),
    which mean nothing without one. None if it is something else."""
    said = re.sub(r"^((please|hey|ok|okay|and|so) )+|( please)+$", "", wakeword.remainder(text))
    said = re.sub(r"^(can|could|would|will) you (please )?", "", said)
    for pattern, found in (_AFTER if is_after else []) + _ALWAYS:
        if re.fullmatch(pattern, said):
            return found
    match = next(filter(None, (re.fullmatch(pattern, said) for pattern in _QUIET)), None)
    if not match:
        return None

    def clock(i, is_other=False):
        if match[i + 3]:
            return "12:00" if match[i + 3] == "noon" else "00:00"
        hour, minute = int(match[i]), int(match[i + 1] or 0)
        if hour > 23 or minute > 59 or match[i + 2] and not 1 <= hour <= 12:
            return None
        if match[i + 2]:
            hour = hour % 12 + (12 if match[i + 2][0] == "p" else 0)
        elif is_other:
            hour = (hour + 12) % 24
        return f"{hour:02}:{minute:02}"
    # "From 10 to 7" is a night, "from 9 to 5 pm" a day.
    begin, end = clock(1), clock(5)
    if not (begin and end):
        return None
    start, stop = minutes(begin), minutes(end)
    is_bare = not match[3] and not match[4] and match[1][0] != "0" and (match[7] or "")[:1] != "p" and match[8] != "noon"
    is_twelve = is_bare and start // 60 == 12
    is_lunch = is_twelve and not match[7] and not match[8] and stop < 300
    begin, end = clock(1, is_bare and 360 <= start < 720 and stop <= start or is_twelve and not is_lunch and stop < 720), clock(5, is_lunch)
    return ("quiet", begin, end) if begin and end and begin != end else None


def reply(wish):
    """Does what a wish says about a setting, and answers. None if it says nothing about one."""
    kind, *given = wish
    begin, end = settings.get("quietFrom"), settings.get("quietTo")
    if kind == "quiet":
        settings.put("quietFrom", given[0])
        settings.put("quietTo", given[1])
        return f"From {given[0]} to {given[1]} I won't speak by myself. Your timers still ring, and what can't wait comes as a line on the screen."
    if kind == "quiet off":
        settings.put("quietFrom", "")
        settings.put("quietTo", "")
        return "You have no quiet hours now."
    if kind == "quiet when":
        return ("You have no quiet hours. Say, for example: set quiet hours from 10 pm to 7 am." if minutes(begin) is None or minutes(end) is None
                else f"Your quiet hours are from {begin} to {end}.")
    if kind != "level":
        return None
    settings.put("proactive", given[0])
    if given[0] == "off":
        return "All right. By myself I'll only tell you about timers, reminders and schedules that you set."
    return (("I'll tell you before an event, and suggest when a skill could start by itself." if given[0] == "more" else "I'll tell you ten minutes before an event, and little else by myself.")
            + ("" if settings.get("readCalendar") else " For events, switch on “Read my calendar” in the settings, under AI."))


def check():
    from unittest import mock
    values = {**settings._values, "proactive": "important", "quietFrom": "22:00", "quietTo": "07:00", "remindDeadlines": True, "mutedKinds": ["meeting"], "notNow": {"reminder": "2027-01-04"}}
    with mock.patch.object(settings, "_values", values), mock.patch.object(settings, "_changed", False):
        monday = datetime(2027, 1, 4, 23)
        assert is_off("reminder", monday) and is_off("reminder", monday + timedelta(hours=4)) and not is_off("reminder", monday + timedelta(hours=6)) and is_off("meeting", monday)
        assert is_quiet(monday) and not is_quiet(monday + timedelta(hours=8))
        turn("meeting", True)
        not_now("habit")
        assert not is_off("meeting") and is_off("habit") and settings.get("notNow").keys() == {"habit"}
        assert reply(("quiet off",)) and not is_quiet(monday) and reply(("level", "more")) and level() == "more"


def check_shared(file):
    """The same sentences and rules hold both systems to the same."""
    cases = json.loads(file.read_text("utf-8"))["moments"]
    for text, found in cases["wishes"]:
        assert wish(text) == tuple(found), f"{text}: {wish(text)}"
    for text, found in cases["after"]:
        assert wish(text, is_after=True) == tuple(found) and wish(text) is None, text
    for text in cases["none"]:
        assert wish(text, is_after=True) is None, f"{text}: {wish(text, is_after=True)}"
    for begin, end, now, found in cases["quiet"]:
        assert is_quiet(datetime.fromisoformat(now), begin, end) == (found == "yes"), (begin, end, now)
    for kind, level, now, found in cases["verdicts"]:
        now = set(now.split())
        assert verdict(kind, level, "off" in now, now) == found, (kind, level, now)

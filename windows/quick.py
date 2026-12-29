"""Everyday commands the app carries out itself, at once and without the AI. Whatever it isn't sure about is left to the AI."""
import json, os, re, subprocess, sys, threading, time
from datetime import datetime
import log, privacy, wakeword

HIDDEN = getattr(subprocess, "CREATE_NO_WINDOW", 0)
ONES = """one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen""".split()
TENS = "twenty thirty forty fifty sixty seventy eighty ninety".split()
_BIT = "(?: a (?:bit|little|little bit|notch))?"
_SOUND = "(?:the |my )?(?:volume|sound)"

SIMPLE = [(re.compile(pattern), command) for pattern, command in [
    (rf"(?:(?:turn |put )?{_SOUND} up|turn up (?:the |my )?(?:volume|sound|music)|turn (?:it|the music) up|(?:make it )?louder|(?:raise|increase) the volume){_BIT}", ("change", 12)),
    (rf"(?:(?:turn |put )?{_SOUND} down|turn down (?:the |my )?(?:volume|sound|music)|turn (?:it|the music) down|(?:make it )?quieter|(?:lower|decrease|reduce) the volume){_BIT}", ("change", -12)),
    (r"mute(?: (?:it|(?:the |my )?(?:sound|volume|pc|laptop|computer|music)))?", ("mute", True)),
    (r"unmute(?: (?:it|(?:the |my )?(?:sound|volume|pc|laptop|computer|music)))?", ("mute", False)),
    (r"(?:pause|stop) (?:the |my |this )?(?:music|song|video|podcast|playback)|pause(?: it)?|stop playing|turn off the music|turn the music off", ("pause",)),
    (r"(?:play|resume|unpause|continue) (?:the |my |this )?(?:music|song|video|podcast|playback)|play|resume|unpause", ("play",)),
    (r"(?:play |skip to |go to )?(?:the )?next (?:song|track)|next|skip(?: (?:it|this|that|(?:the |this )?(?:song|track)))?", ("next",)),
    (r"(?:play |go back to |go to )?(?:the )?(?:previous|last) (?:song|track)|previous|go back a (?:song|track)", ("previous",)),
    (r"(?:turn )?(?:the )?(?:screen )?brightness up|turn up the brightness|(?:increase|raise) the brightness|(?:make it |make the screen )?brighter", ("brightness", 20)),
    (r"(?:turn )?(?:the )?(?:screen )?brightness down|turn down the brightness|(?:decrease|lower) the brightness|(?:make it |make the screen )?dimmer|dim the screen", ("brightness", -20)),
    (r"scroll down(?: a (?:bit|little|page))?(?: (?:in|on) (?:this|the) (?:window|page))?", ("scroll", "down")), (r"scroll up(?: a (?:bit|little|page))?(?: (?:in|on) (?:this|the) (?:window|page))?", ("scroll", "up")),
    (r"what time is it|(?:what|what is|tell me) the time|(?:do you know|tell me) what time it is", ("time",)),
    (r"what (?:day|date) is it(?: today)?|(?:what|what is) the day(?: today)?|(?:what|what is) the date(?: today)?|(?:what|what is) today date", ("date",)),
]]


def commands_in(text, name=None, learned=None, apps=None):
    """Several commands in one sentence only count if every one of them is known. None if the AI has to do it."""
    apps = installed() if apps is None else apps
    said = plain(wakeword.remainder(text, name, learned))
    if not said:
        return None
    if one := _command(said, apps):
        return [one]
    known = []
    for part in said.replace(" and then ", " and ").replace(" then ", " and ").split(" and "):
        command = _command(part, apps) or (known and known[-1][0] == "open" and _command("open " + part, apps))  # "open Notes and Mail"
        if not command:
            return None
        known.append(command)
    # "Set a timer for 20 minutes, then stop the music" means later, and an app that is still opening can't be played or scrolled.
    kinds = {c[0] for c in known}
    if "timer" in kinds and len(kinds) > 1 or kinds & {"open", "workspace"} and kinds & {"play", "pause", "next", "previous", "scroll"}:
        return None
    return known


def plain(said):
    """Without the words that mean nothing here."""
    said = " ".join(re.sub(r"\b(please|right now|now|just|for me|hey|ok|okay|um|uh)\b", " ", said).split())
    return re.sub(r"^(can|could|would|will) you ", "", said)


def _command(said, apps):
    if match := re.fullmatch(rf"(?:(set|turn|put|change|lower|decrease|reduce|raise|increase) )?{_SOUND}(?: (up|down))?(?: (to|at|by))? (\d{{1,3}})(?: percent)?", _digits(said)):
        verb, way, how, level = match[1], match[2], match[3], int(match[4])
        if level > 100:
            return None
        # "Up 10" and "by 10" are steps; "to 10", or a bare number, is the level itself.
        is_down = way == "down" or verb in ("lower", "decrease", "reduce")
        return ("change", -level if is_down else level) if how == "by" or way and not how else ("volume", level)
    for pattern, command in SIMPLE:
        if pattern.fullmatch(said):
            return command
    if match := re.fullmatch(r"(?:cancel|stop|delete|clear|remove|turn off) (?:(all|both) )?(?:of )?(?:the |my )?(?:(.+) )?(timers?)", said):
        return "cancel timer", "all" if match[1] or match[3] == "timers" and not match[2] else match[2] or ""
    if match := (re.fullmatch(r"how (?:long|much time|much) (?:is |do i have |have i got )?(?:left|remaining)(?: (?:on|in|for) (?:the |my )?(?:(.+) )?timers?)?", said)
                 or re.fullmatch(r"how (?:long|much time) (?:does |has )?(?:the |my )?(?:(.+) )?timer(?: have| got)? left", said)):
        return "time left", match[1] or ""
    start = r"(?:(?:set|start|make|create|put on|give me|i need) )?(?:me )?(?:an? |the |my |another )?"
    match = re.fullmatch(start + r"(?:new |second )?(?:(\w+(?: \w+)?) )?timer (?:for |of |to )?(.+)", said)
    if match and (length := seconds_in(match[2])):
        label = match[1] or ""
        no = "cancel stop pause reset restart extend add no not don dont resume delete clear remove change is was how".split()
        return None if label.split(" ")[0] in no else ("timer", length, label)
    match = re.fullmatch(start + r"(.+?) timer", said)
    if match and (length := seconds_in(match[1])):
        return "timer", length, ""
    import summary  # it needs parts that need this one
    if when := summary.span(said):
        return "summary", when
    if when := summary.due_span(said):
        return "due", when
    if match := re.fullmatch(r"(open|launch|show|bring up|pull up|close|hide)(?: up)?(?: me)? (?:the |your |my )?command cent(?:re|er)(?: window)?", said):
        return "centre", match[1] not in ("close", "hide")
    for verb, pattern in [("open", r"(?:open|launch)(?: up)? (?:the |my )?(.+?)(?: app| application)?"), ("quit", r"quit (?:the )?(.+?)(?: app| application)?")]:
        if (match := re.fullmatch(pattern, said)) and (app := _app(match[1], apps)):
            return verb, app
    import workspaces
    item = workspaces.opened_by(said)
    return ("workspace", item) if item else None


# Understanding

def _digits(text):
    """"Twenty five" gives "25"."""
    rest = f" {text} "
    for t, ten in enumerate(TENS, 2):
        for o, one in enumerate(ONES[:9], 1):
            rest = rest.replace(f" {ten} {one} ", f" {t * 10 + o} ")
        rest = rest.replace(f" {ten} ", f" {t * 10} ")
    for o, one in enumerate(ONES, 1):
        rest = rest.replace(f" {one} ", f" {o} ")
    return rest.strip()


def seconds_in(text):
    """"1 hour and 30 minutes", "half an hour", "five minutes". None if there is anything else in it."""
    plain = f" {text} "
    for words, meant in [(" and a half hours ", " hours 30 minutes "), (" and a half minutes ", " minutes 30 seconds "), (" an hour and a half ", " 90 minutes "),
                         (" a minute and a half ", " 90 seconds "), (" a quarter of an hour ", " 15 minutes "), (" quarter of an hour ", " 15 minutes "),
                         (" half an hour ", " 30 minutes "), (" half hour ", " 30 minutes "), (" half a minute ", " 30 seconds "),
                         (" an hour ", " 1 hour "), (" a minute ", " 1 minute "), (" and ", " ")]:
        plain = plain.replace(words, meant)
    match = re.fullmatch(r"(?:(\d{1,2}) hours?)? ?(?:(\d{1,3}) (?:minutes?|mins?))? ?(?:(\d{1,3}) (?:seconds?|secs?))?", _digits(plain))
    total = match and sum(int(n or 0) * size for n, size in zip(match.groups(), (3600, 60, 1)))
    return total if total and total <= 24 * 3600 else None


def _app(name, apps):
    """The name of an installed app."""
    if name in apps:
        return name
    if same := next((a for a in apps if a.replace(" ", "") == name.replace(" ", "")), None):
        return same
    if name in ("code", "vs code") and "visual studio code" in apps:
        return "visual studio code"
    if made := next((f"{maker} {name}" for maker in ("microsoft", "google", "adobe") if f"{maker} {name}" in apps), None):
        return made
    longer = [a for a in apps if a.startswith(name + " ")]  # "Brave" for Brave Browser
    return longer[0] if len(name) > 3 and len(longer) == 1 else None


_apps, _looked = {}, float("-inf")


def installed():
    """What the Start menu offers: {name in plain words: id}. Looking takes a second, so it happens aside."""
    global _looked
    if sys.platform == "win32" and time.monotonic() - _looked > 600:
        _looked = time.monotonic()
        threading.Thread(target=find_apps, daemon=True).start()
    return _apps


def find_apps():
    global _apps
    shell = "[Console]::OutputEncoding = [Text.Encoding]::UTF8; ConvertTo-Json -Compress @(Get-StartApps | Select-Object Name, AppID)"
    try:
        found = json.loads(powershell(shell) or "[]")
    except ValueError:
        return
    # A site or a manual in the Start menu is no app.
    apps = {wakeword.words(a["Name"]): a["AppID"] for a in found if not re.search(r"://|\.(url|txt|htm|html|pdf|chm)$|uninstall", a["AppID"] + a["Name"], re.I)}
    if apps:
        _apps = apps


def powershell(script, environment=None, timeout=60):
    """What a script of our own prints, or None if it fails. Slow: call it off the main thread."""
    try:
        done = subprocess.run(["powershell", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script], stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE, creationflags=HIDDEN, timeout=timeout, env={**os.environ, **(environment or {})})
    except (OSError, subprocess.TimeoutExpired) as problem:
        log.add("a script did not run", problem)
        return None
    if done.returncode:
        log.add("a script failed", code=done.returncode)
        return None
    return done.stdout.decode("utf-8", "replace")


# Doing

def show_centre(is_open):
    """Its own window. The app puts its own way here."""


def run(command, timers):
    """(what to show, whether to say it too), or None if it can't be done this way, so that the AI can try."""
    kind, *given = command
    if kind == "timer":
        timers.start(*given)
        return f"Timer set for {spoken(given[0])}", False
    if kind == "cancel timer":
        return timers.cancel(given[0])
    if kind == "time left":
        return None if not given[0] and not timers.running else (timers.left(given[0]), True)
    if kind == "time":
        return f"It's {clock(datetime.now())}.", True
    if kind == "date":
        now = datetime.now()
        return f"It's {now:%A} {now.day} {now:%B}.", True
    if kind in ("summary", "due"):
        import summary
        return (summary.text if kind == "summary" else summary.due)(given[0]), True
    if kind == "workspace":
        import workspaces
        return workspaces.start(given[0])
    if kind == "centre":
        show_centre(given[0])
        return "Done", False
    if sys.platform != "win32":
        return None
    import win
    try:
        if kind in ("volume", "change", "mute"):
            with win.Speakers() as speakers:
                if kind == "mute":
                    speakers.mute(given[0])
                    return "Done", False
                level = given[0] if kind == "volume" else max(0, min(100, speakers.level() + given[0]))
                speakers.set_level(level)
                if level:
                    speakers.mute(False)
                return f"Volume {level}%", False
        if kind in ("play", "pause"):  # one key does both, so look first which of the two it would do
            if is_playing() != (kind == "pause"):
                return None
            win.press(0xB3)
        elif kind in ("next", "previous"):
            win.press(0xB0 if kind == "next" else 0xB1)
        elif kind == "scroll":
            import elements
            if win.process_of(win.front_window()) == os.getpid() or elements.refusal(win.program_of(win.front_window()) or "", ""):
                return None
            win.press(0x22 if given[0] == "down" else 0x21)
        elif kind == "brightness":
            if not can_dim:
                return None
            script = ("$now = (Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness | Select-Object -First 1).CurrentBrightness; "
                      f"$to = [Math]::Max(5, [Math]::Min(100, $now + {given[0]})); Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightnessMethods | "
                      "Invoke-CimMethod -MethodName WmiSetBrightness -Arguments @{Timeout = 0; Brightness = [byte]$to}")
            threading.Thread(target=powershell, args=(script,), daemon=True).start()
        elif kind == "open":
            subprocess.Popen(["explorer.exe", f"shell:AppsFolder\\{_apps[given[0]]}"])
        elif kind == "quit":
            return ("Done", False) if _quit(given[0]) else None
    except (OSError, KeyError) as problem:
        log.add("a quick command failed", problem)
        return None
    return "Done", False


def programs(app):
    """The names its program may have. Office's programs have names of their own."""
    app = wakeword.words(app)
    name = {"microsoft word": "winword", "microsoft excel": "excel", "microsoft powerpoint": "powerpnt", "visual studio code": "code",
            "microsoft edge": "msedge", "calculator": "calculatorapp", "google chrome": "chrome"}.get(app)
    return {name} if name else {app.replace(" ", ""), *app.split()[-1:]}


def _quit(app):
    """Closes the windows of a program with that name."""
    import win
    names = programs(app)
    mine = [w for w, process, *_ in win.windows() if process != os.getpid() and win.program_of(w).lower().replace(" ", "") in names]
    return bool([win.close(w) for w in mine])


can_dim = False  # most screens on a desk can't be dimmed this way


def look_for_brightness():
    global can_dim
    can_dim = bool((powershell("(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness -ErrorAction SilentlyContinue).CurrentBrightness") or "").strip())


def is_playing():
    if sys.platform != "win32":
        return False
    import win
    try:
        with win.Speakers() as speakers:
            return speakers.is_playing()
    except OSError:
        return False


def clock(when):
    from PySide6.QtCore import QLocale, QTime
    return QLocale.system().toString(QTime(when.hour, when.minute), QLocale.FormatType.ShortFormat)


def spoken(seconds):
    parts = [(seconds // 3600, "hour"), (seconds // 60 % 60, "minute"), (seconds % 60, "second")]
    return " and ".join(f"{n} {unit}{'' if n == 1 else 's'}" for n, unit in parts if n) or "no time"


class Timers:
    def __init__(self, on_ring):
        self.running, self._on_ring = [], on_ring  # (when it ends, seconds, name)
        self._is_kept = False  # on the disk, so that they outlast the app. Not for private ones
        self._private = []  # those of a private session

    def start(self, seconds, label):
        name = f"{label or re.sub(r's(?= |$)', '', spoken(seconds))} timer"  # "5 minute timer"
        self.running.append((time.time() + seconds, seconds, name))
        if privacy.is_on:
            self._private.append(self.running[-1])
        else:
            self._keep()

    def _keep(self):
        import forge
        if self._is_kept:
            forge.keep_timers([t for t in self.running if t not in self._private])

    def load(self, now=None):
        """Those from before the app was closed. Returns the ones that ended meanwhile, as something to say."""
        import forge
        now, saved = now or time.time(), forge.timers()
        self.running, self._is_kept = [*self.running, *(t for t in saved if t[0] > now)], True
        over = [t for t in saved if t[0] <= now]
        if over:
            self._keep()
        return [f"Your {name} was up at {datetime.fromtimestamp(end):{'%H:%M' if now - end < 43200 else '%H:%M on %A'}}, while I was closed." for end, _, name in over]

    def end_private(self):
        self.running, self._private = [t for t in self.running if t not in self._private], []

    def check(self):
        """Call this every second. It goes by the clock, also if the PC slept."""
        for timer in [t for t in self.running if t[0] <= time.time()]:
            self.running.remove(timer)
            self._keep()
            self._on_ring(timer[2])

    def _find(self, which):
        """The timers meant by "pasta", "5 minute", or nothing for all of them."""
        return [t for t in self.running if which in ("", "all") or t[2] == f"{which} timer" or t[1] == seconds_in(which)]

    def _missing(self, which):
        return f"I have no {which} timer, only the {_names(self.running)}." if self.running else "No timer is running."

    def cancel(self, which):
        found = self._find(which)
        if not found:
            return self._missing(which), True
        if which != "all" and len(found) > 1:
            return f"Which one? Say “cancel the {found[0][2]}”, or “cancel all timers”. I have the {_names(found)}.", True
        self.running = [t for t in self.running if t not in found]
        self._keep()
        return f"Cancelled the {_names(found)}", False

    def left(self, which):
        found = sorted(self._find(which))
        if not found:
            return self._missing(which)
        texts = [(spoken(max(1, round(end - time.time()))).capitalize() + " left", name) for end, _, name in found]
        return " ".join(f"{text}." if len(found) == 1 else f"{text} on the {name}." for text, name in texts)


def _names(timers):
    names = [name for _, _, name in timers]
    return " and ".join([", ".join(names[:-1]), names[-1]] if len(names) > 1 else names)


# Endings

MORE = set("""and or but so because then the a an to for of with at from about into like my your our his their if when which um uh called named saying says
    also plus between than as""".split())
MAYBE = set("in on by that this is are was whether who me all some not it where how".split())  # more may follow
STARTS = wakeword.COMMANDS | wakeword.QUESTIONS | set("can could would will is are do does did where which".split())


def ending(text, name=None, learned=None, apps=None):
    """Whether a sentence sounds finished, to answer sooner without cutting anyone off."""
    said = wakeword.remainder(text, name, learned).split()
    if wakeword.is_all(text, name, learned):
        return "name"
    if commands_in(text, name, learned, apps):
        return "command"
    if said and said[-1] in MORE:
        return "open"  # it stops on a word like "and", so more must follow
    if len(said) > 2 and said[-1] not in MAYBE and said[0] in STARTS:
        return "sentence"
    return "unclear"


def wait(ending, usual):
    """How long to wait after the last word. The setting is the usual wait."""
    return {"name": min(usual, 1.1), "command": min(usual, max(0.7, usual * 0.5)), "sentence": min(usual, max(1.1, usual * 0.75)), "open": max(usual + 0.7, 1.6)}.get(ending, usual)


def check():
    """Which requests the app handles without the AI. Nothing here is carried out."""
    apps = {name: name for name in ("notes", "mail", "google chrome", "settings", "microsoft word", "microsoft excel", "brave browser")}
    known = lambda text: commands_in(text, "Eris", [], apps)
    for text, wanted in {
        "Eris, turn the volume up.": [("change", 12)], "Can you turn it down please?": [("change", -12)], "Set the volume to 40%": [("volume", 40)], "Mute the sound": [("mute", True)],
        "Pause the music": [("pause",)], "Next song please": [("next",)], "Scroll down a bit": [("scroll", "down")], "Brightness up": [("brightness", 20)], "Eris, open Notes.": [("open", "notes")],
        "Open up Chrome": [("open", "google chrome")], "Quit Brave": [("quit", "brave browser")], "Eris, open the command centre.": [("centre", True)], "Can you open up your command center please?": [("centre", True)], "Close the command centre": [("centre", False)], "Open Notes and turn the volume down": [("open", "notes"), ("change", -12)],
        "Open Mail and Word": [("open", "mail"), ("open", "microsoft word")], "Lower the volume by five": [("change", -5)], "Turn the volume down to twenty": [("volume", 20)],
        "What time is it, Eris?": [("time",)], "What's the date today?": [("date",)], "Set a timer for five minutes": [("timer", 300, "")], "Set a pasta timer for 1 hour and 30 minutes": [("timer", 5400, "pasta")],
        "Start a 10-minute timer": [("timer", 600, "")], "Timer for half an hour": [("timer", 1800, "")], "Set a timer for twenty five minutes": [("timer", 1500, "")], "Cancel the pasta timer": [("cancel timer", "pasta")],
        "Cancel all timers": [("cancel timer", "all")], "How long is left on my pasta timer": [("time left", "pasta")], "Set a rice cooker timer for a quarter of an hour": [("timer", 900, "rice cooker")]}.items():
        assert known(text) == wanted, f"{text}: {known(text)}"
    for text in ["Open Microsoft", "Open the command centre settings", "Open the report I made yesterday", "Open Notes and write a shopping list", "Play some jazz", "Set the volume to 400", "What time is it in Tokyo", "Remind me in five minutes", "Set a timer",
                 "Turn up the heating", "Close Notes", "Mute the group chat", "Scroll down to the comments", "Set a timer for 20 minutes then stop the music", "Cancel timer for 5 minutes", "No timer for 5 minutes",
                 "Open Notes and scroll down", "Continue", "Open YouTube", ""]:
        assert known(text) is None, text
    sounds = lambda text: ending(text, "Eris", [], apps)
    assert sounds("Eris") == sounds("Hey, Eris?") == sounds("Iris, Iris. Eris!") == "name" and sounds("Eris, what") == "unclear"
    assert (sounds("Eris, open Notes"), sounds("Open Notes and"), sounds("What's the weather like in London"), sounds("What is the weather in")) == ("command", "open", "sentence", "unclear")
    assert wait("command", 0.3) == 0.3 and wait("sentence", 3) == 2.25 and wait("open", 0.8) == 1.6 and spoken(5400) == "1 hour and 30 minutes"
    rung = []
    timers = Timers(rung.append)
    timers.start(300, "")
    timers.start(600, "pasta")
    assert timers.left("pasta") == "10 minutes left." and timers.cancel("")[0].startswith("Which one?") and timers.cancel("5 minute") == ("Cancelled the 5 minute timer", False)
    timers.running = [(0, 600, "pasta timer")]
    timers.check()
    assert rung == ["pasta timer"] and timers.left("") == "No timer is running."

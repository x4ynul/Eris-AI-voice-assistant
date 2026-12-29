"""What is kept and for how long: private sessions, hidden secrets, excluded apps, and the copies that Claude Code makes."""
import os, re, shutil, sys, time, uuid
from pathlib import Path
import files, log, settings, wakeword
if sys.platform == "win32":
    import win

is_on = False  # a private session. Never saved itself, so it also ends when the app quits

_SESSION = "(?:(?:the|this|my|our|a|an) )?(?:new )?(?:private|incognito) (?:session|mode|conversation|chat)"


def wants_session(text, name=None, learned=None):
    """True for "Eris, start a private session", False for "end the private session", None for anything else."""
    said = re.sub(r"^(?:(?:please|hey|ok|okay|now|just|can you|could you|will you|let|lets|let s|i want to|i d like to) )+|(?: (?:please|now|right now|again|thanks|thank you|for me))+$",
                  "", wakeword.remainder(text, name, learned))
    # Whole sentences only: "open a private window" and "what is a private session" are for the AI.
    if re.fullmatch(f"(?:end|stop|exit|leave|quit|close|finish|disable|deactivate|(?:turn|switch) (?:off|of)|(?:get|come|switch|go) (?:back )?out of) {_SESSION}"
                    f"|(?:turn|switch) {_SESSION} (?:off|of)|{_SESSION} (?:off|over)", said):
        return False
    return True if re.fullmatch(f"(?:(?:start|begin|open|enter|enable|activate|use|have|(?:turn|switch) on|(?:go|switch|change)(?: in)?(?: to)?) )?{_SESSION}(?: on)?"
                                f"|(?:turn|switch) {_SESSION} on|go (?:private|incognito)", said) else None


def keeps_talks():
    """Whether what is said now may be saved."""
    return settings.get("saveTalks") and not is_on


# Secrets
# shortcut: it goes by how they look or what is written before them, so a password alone in a sentence stays. Ask the user for words to hide if that is not enough.

MARK = "•••"
_VALUE = r"""("[^"]*"|'[^']*'|[^\s&;|,"']+)"""
# The same as in Sources/Privacy.swift. Both have to pass "hides" in tests/phrases.json. The first two are secrets as a whole, the others keep the words before one.
_WHOLE = [re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(?:-----END [A-Z ]*PRIVATE KEY-----|\Z)"),
          re.compile(r"\b[spr]k[-_](?=[\w-]{0,60}\d)[\w-]{16,}|\bgh[pousr]_\w{20,}|\bgithub_pat_\w{20,}|\bglpat-[\w-]{16,}|\bxox[a-z]-[\w-]{10,}|\b(?:AKIA|ASIA)[A-Z0-9]{16}\b|\bAIza[\w-]{30,}|\bhf_\w{20,}|\bnpm_\w{20,}|\beyJ[\w-]{8,}\.[\w-]{8,}(?:\.[\w-]*)?")]
_AFTER = [re.compile(pattern) for pattern in (
    r"""(://[^\s/:@"']*:)[^\s/@"']+(?=@)""",
    r"""(?i)(authorization["']?\s*[:=]\s*["']?(?:\w+\s+)?)[^\s"']+""",
    r"(?i)(\b(?:bearer|basic|token)\s+)(?=[\w.~+/=-]*\d)[\w.~+/=-]{8,}",
    r"""(?i)((?:^|[^a-z])(?:(?:passwort|kennwort|mot de passe|contrase[nñ]a|senha|wachtwoord|l[oö]senord|has[lł]o|пароль|密码|密碼|パスワード|password|passwd|passphrase|passcode|pwd|secret|api[_-]?key|access[_-]?key|private[_-]?key|(?:access|refresh|auth|session|client|api|bot)[_-]?(?:token|secret)|token(?!s)|credential)[\w-]{0,40}|[a-z0-9_]{0,40}_key|pass|pin)["']?\s*[=:]\s*)""" + _VALUE,
    r"(?i)(\s--?(?:password|passwd|pass|pwd|token|secret|api-?key)\s+)" + _VALUE,
    r"""(\s(?:-u[\s=]*|--user[\s=]+)["']?(?!\d+:\d+(?:\s|$))[^\s:"']+:)[^\s"']+""",
    r"(?i)(\b(?:password|passcode|passphrase|pin(?: code| number)?|security code|cvv)(?: (?:for|to|of|on) [\w' ]{1,30}?)?(?: (?:is|was)|['’]s):?\s+)" + _VALUE,
    r"(\bsshpass\s+-p\s*)" + _VALUE,
    r"""(\b(?:mysql|mysqldump|mariadb)\b[^\n|;]{0,200}?\s-p)[^\s"']+""",
    r"(?i)(\b(?:password|passcode|pin)\s+)(?=\S*\d)\S{4,}")]


def hide(text):
    """Takes passwords, keys and card numbers out of a text before it is kept or shared."""
    for pattern in _WHOLE:
        text = pattern.sub(MARK, text)
    for pattern in _AFTER:
        text = pattern.sub(rf"\1{MARK}", text)
    return re.sub(r"\b\d(?:[ -]?\d){12,18}\b", lambda number: MARK if _is_card(number[0]) else number[0], text)


_WORD = r'''(?:(?<![^\W_])(?:passwords?|passwort|passwörter|kennwort|passwd|pwd|pw|passcode|passphrase|mot de passe|contrase[nñ]a|senha|wachtwoord|l[oö]senord|has[lł]o|пароль|pin|(?:seed|recovery) phrase|wiederherstellungsphrase)(?![^\W\d_])|密码|密碼|パスワード)'''
_NAMED = re.compile(_WORD, re.I)
# "Passwort ist zebra77", "PIN 4711"
_SAID = re.compile(r'''(?:WORD[ ]?\d?[ ]*(?:[:=][ ]*|[ ](?:lautet|ist|is|es|est|was|war)[ ]*:?[ ]+|[ ]+)["\'„“]?(?=\S*\d)(?=\S*[^\W\d_])\S{5,}|WORD[ ]+lautet[ ]+\S|WORD[ ]*：[ ]*\S|(?<!\w)pin\W{1,3}\d{4,8}(?!\w)|(?<!\w)(?:zugangsdaten|anmeldedaten|credentials)[ ]*[:：][ ]*\S)'''.replace("WORD", _WORD), re.I)
_ALONE = re.compile(r'''(?:(?!(?:a|an|the|and|or|with|by|to|of|no|ein|das)[ ])[\w-]+[ ]){0,3}WORD[ ]*[:：]?'''.replace("WORD", _WORD), re.I)


def is_in_file(text):
    """Whether a file seems to hold a secret. Also a table with a column or a row for passwords, or a line with only that word before one: what stands there can be one."""
    if hide(text) != text or _SAID.search(text):
        return True
    if not _NAMED.search(text):
        return False
    lines = [line for line in (line.strip(" \r") for line in text.splitlines()) if line]
    for i, line in enumerate(lines):
        if not _NAMED.search(line):
            continue
        beside = lines[max(i - 1, 0):i] + lines[i + 1:i + 2]
        for sign in "\t,;|":  # a sentence has commas, too, but not as many as the line beside it
            count = line.count(sign)
            if count and (sign == "\t" or any(other.count(sign) >= count for other in beside)) and any(
                    len(cell) <= 40 and len(cell.split()) <= 4 and _NAMED.search(cell) and not re.match(r" *(?:a|an|the|and|or|your|my|no) ", cell, re.I) for cell in line.split(sign)):
                return True
        if i + 1 < len(lines) and _ALONE.fullmatch(line) and (line[-1] in ":：" or " " not in lines[i + 1]):
            return True
    return False


def _is_card(number):
    """The check digit that every card number has."""
    digits = [int(d) for d in number if d.isdigit()][::-1]
    return sum(d if i % 2 == 0 else d * 2 - 9 * (d > 4) for i, d in enumerate(digits)) % 10 == 0


# Excluded apps: names of programs, such as "signal". The user doesn't want them looked at, read or controlled. Opening them is fine.

_ALSO = {"olk": "outlook", "winword": "word", "powerpnt": "powerpoint", "msedge": "microsoft edge", "ms-teams": "teams"}


def _names(name):
    """An app goes by several: "WhatsApp.Root" is WhatsApp, and "winword" is Word."""
    return {name.lower(), name.lower().split(".")[0], _ALSO.get(name.lower(), name.lower())}


def excluded(app):
    """The app on the list that a program is, if any."""
    return next((name for name in settings.get("excludedApps") if app.lower() in _names(name)), None)


def excluded_in(command):
    """The one that a command names. Only on its own, because "Mail the parcel" is not about Mail."""
    for quoted, quoted_too, bare in re.findall(r"""'([^'\n]*)'|"([^"\n]*)"|([^\s;|&(){}=,'"]+)""", command):
        word = (quoted or quoted_too or bare).lower()
        scheme = re.match(r"([a-z][\w+.-]+):", word)  # not the letter of a drive
        word = scheme[1] if scheme else re.sub(r"\.(?:exe|lnk|application)(?:\.\d+)?$", "", re.split(r"[\\/]", word)[-1])
        if word and (name := excluded(word)):
            return name


def excluded_titled(title):
    """AppActivate takes a window whose title is, begins or ends with this."""
    title = title.lower()
    running = [win.program_of(window) for window, _, name, *_ in win.windows() if name.lower().startswith(title) or name.lower().endswith(title)] if sys.platform == "win32" else []
    return next((name for app in running if (name := excluded(app))), None) or next(
        (name for name in settings.get("excludedApps") if any(re.search(rf"(?<!\w){re.escape(word)}(?!\w)", title) for word in _names(name))), None)


def is_excluded_place(path):
    """Where such an app keeps what it knows: below AppData, in a folder with its name, possibly inside one of its maker."""
    return any(re.search(rf"\\appdata\\(?:roaming|local|locallow)\\(?:[^\\]+\\)?{re.escape(word)}(?:[\\\s\"']|$)", path, re.I) for name in settings.get("excludedApps") for word in _names(name))


# Claude Code keeps a copy of every conversation of its own, in a file named after the session.

claude_folder = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude") / "projects"
unwanted = set()  # those of deleted conversations. Claude may still write to one until its process ends, and it goes again then


def forget(sessions):
    def is_id(text):  # it becomes part of a path
        try:
            return str(uuid.UUID(text)) == text.lower()
        except (ValueError, AttributeError, TypeError):
            return False
    ids, folder = {id for id in sessions if is_id(id)}, claude_folder  # where it is now: a self-check changes it
    unwanted.update(ids)

    def work():
        for project in folder.iterdir() if folder.is_dir() else ():
            for id in ids:
                try:
                    (project / f"{id}.jsonl").unlink(missing_ok=True)
                    if (project / id).is_dir():
                        shutil.rmtree(project / id)
                except OSError as problem:  # in use. The others still go, and this one when its process ends or the app quits
                    log.add("a copy of Claude was not deleted", problem)
    if ids:
        files.do(work)


# How long conversations and the activity list are kept

DAYS = [(7, "Week"), (30, "Month"), (90, "3 months"), (0, "No limit")]


def old(days, now=None):
    """The conversations and the number of actions that are older."""
    import activity, talks
    start = (now or time.time()) - days * 86400 if days > 0 else 0
    return [t for t in talks.everything if t.updated < start and t.id != talks.current], sum(act.time < start for act in activity.acts)


def apply(now=None):
    import activity, talks
    now = time.time() if now is None else now
    if (days := settings.get("keepDays")) > 0 and now:
        gone, count = old(days, now)
        if gone:
            talks.delete(gone)
        if count:
            activity.forget(now - days * 86400)


def confirmed_date():
    """The date to go by when nobody has confirmed anything: the one of the last time, six hours or a start ago.
    So one start with a wrong clock deletes nothing."""
    now, last = time.time(), settings.get("seenAt")
    settings.put("seenAt", now)
    return min(now, last)


def check():
    """Nothing here touches the user's own files."""
    global is_on, claude_folder
    import tempfile
    from types import SimpleNamespace
    from unittest import mock
    import activity, brain, guard, provider, quick, talks
    with tempfile.TemporaryDirectory() as place:
        place, before = Path(place), (claude_folder, settings.folder, dict(settings._values), talks.everything, activity.acts)
        claude_folder, settings.folder = place / "projects", place / "eris"
        talks.everything, activity.acts, changed = [], [], activity.on_change
        activity.on_change = lambda: None
        try:
            # Deleting a conversation takes the copy of Claude Code along, and nothing else.
            settings._values.update(saveTalks=True, keepDays=0, excludedApps=[], seenAt=0)
            id, other, project = str(uuid.uuid4()), str(uuid.uuid4()), claude_folder / "C--a-b"
            (project / id / "tool-results").mkdir(parents=True)
            for name in (id, other):
                (project / f"{name}.jsonl").write_text("x")
            talks.start_new()
            talks.keep([talks.Entry(True, "How tall is Big Ben?")])
            talk = talks.current
            link = SimpleNamespace(provider="claude", session=id, arguments=[], close=lambda: None)
            job, eris = brain.Job("x", False), brain.Brain(lambda action: action())
            job.talk, job.link = talk, link
            eris._receive(job, "session", id, None)
            assert eris._session
            talks.keep([talks.Entry(True, "And the Shard?")])  # goes on, and still knows it
            files.finish()
            assert talks.load()[0].sessions == [id]
            talks.delete(talks.everything)
            forget(["../C--a-b", "", None])
            files.finish()
            with mock.patch.object(brain, "Link", lambda provider, arguments, session, post: SimpleNamespace(session=session)):
                assert eris._connect(False, "claude").session is None  # what was deleted is not resumed
            left = lambda: sorted(file.name for file in place.rglob("*") if file.is_file())
            assert left() == [f"{other}.jsonl"], left()
            talks.add_session(other, talk)  # it began after the conversation was deleted
            files.finish()
            assert not left() and unwanted >= {id, other}

            # Nothing of a private session is written, and nothing of it can be used later.
            timers = quick.Timers(print)
            timers.start(600, "tea")
            is_on = True
            timers.start(600, "secret")
            assert provider.UNSAVED in provider.arguments("claude", "") and not keeps_talks()
            talks.start_new()
            talks.keep([talks.Entry(True, "a secret")])
            activity.add("a secret", "Ran a command", "x")
            files.finish()
            assert not left() and len(activity.acts) == 1
            activity.end_private()
            is_on = False
            timers.end_private()
            assert [t[2] for t in timers.running] == ["tea timer"]
            assert not activity.acts and provider.UNSAVED not in provider.arguments("claude", "")
            activity.add("my password is hunter2", "Ran a command", "x")
            files.finish()
            assert "hunter2" not in (settings.folder / "activity.json").read_text("utf-8") and len(activity.acts) == 1

            # How long things are kept.
            activity.acts[0].time -= 8 * 86400
            talks.start_new()
            talks.keep([talks.Entry(True, "old")])
            talks.everything[0].updated -= 8 * 86400
            apply()  # no limit
            assert len(activity.acts) == 1 and not old(7)[0]  # the one on screen stays
            talks.start_new()
            assert len(old(7)[0]) == 1 and old(30) == ([], 0)
            settings._values["keepDays"] = 7
            with mock.patch.object(settings, "put", lambda key, value: settings._values.update({key: value})):
                apply(confirmed_date())  # the first start only looks at the clock
                assert activity.acts and talks.everything
                apply(confirmed_date())
            assert not activity.acts and not talks.everything
            settings._values["saveTalks"] = False
            assert provider.UNSAVED in provider.arguments("claude", "")

            # Excluded apps.
            power = lambda command, front="chrome": guard.excluded(guard.Step("1", "PowerShell", {"command": command}), front)
            press = "(New-Object -ComObject WScript.Shell).SendKeys('a')"
            assert not power(press, "signal")
            settings._values["excludedApps"] = ["Signal", "WINWORD"]
            assert power(press, "signal") == "Signal" and power(press) is None and power("Start-Process signal") is None and power("echo Signal") is None
            assert power(f"Start-Process signal; {press}") == "Signal" and power("$w = New-Object -ComObject Word.Application") == "WINWORD"
            assert power("(New-Object -ComObject WScript.Shell).AppActivate('Signal')") == "Signal" and power(press, "signals") is None
            settings._values["excludedApps"] = ["Mail", "WhatsApp.Root", "Signal"]
            shell = "$w = New-Object -ComObject WScript.Shell; "
            assert power(shell + "$w.AppActivate('WhatsApp')") and power(f"Start-Process 'signal://x'; {press}") and power(f"Start-Process C:\\a\\Signal.exe; {press}")
            assert not power(shell + "$w.Popup('Mail the parcel')") and not power(f"Start-Process https://mail.google.com; {press}")
            with mock.patch(f"{__name__}.excluded_titled", lambda title: "Mail" if title == "Dear John" else None):
                assert power(f"{shell}$w.AppActivate('Dear John'); $w.SendKeys('^c')") == "Mail"
            assert guard.holds_secrets(guard.HOME + r"\AppData\Roaming\Signal\a") and not is_excluded_place(r"C:\Users\me\Documents\Signal\a")
        finally:
            files.finish()
            is_on, activity.on_change = False, changed
            claude_folder, settings.folder, settings._values, talks.everything, activity.acts = before
            talks.start_new()

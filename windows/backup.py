"""Everything that makes this Eris, in one encrypted file: what `portable` holds, with the private notes, and skills, workspaces, decisions, pronunciations and settings.
Not in it: keys, permissions, approvals, conversations and the activity. The same file as in Sources/Backup.swift; both have to open tests/everything.erisbackup."""
import base64, ctypes, hashlib, json, ntpath, os, re, sys, time, unicodedata
from dataclasses import asdict, dataclass, field, replace
import activity, chronos, forge, guard, liking, memory, moments, portable, pronunciation, settings, skill, teach, voices, wakeword, workspaces
from portable import Problem

ENDING, ROUNDS, SHORTEST = "erisbackup", 600_000, 10
_MARK = b"eris-backup 1"
_DAMAGED = "That password doesn't open this file, or the file is damaged. Nothing was changed."


# The lock

class _Mode(ctypes.Structure):
    """BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO"""
    _fields_ = [("size", ctypes.c_ulong), ("version", ctypes.c_ulong), ("nonce", ctypes.c_char_p), ("nonce_size", ctypes.c_ulong), ("extra", ctypes.c_char_p), ("extra_size", ctypes.c_ulong),
                ("tag", ctypes.c_void_p), ("tag_size", ctypes.c_ulong), ("mac", ctypes.c_void_p), ("mac_size", ctypes.c_ulong), ("done", ctypes.c_ulong), ("data", ctypes.c_ulonglong), ("flags", ctypes.c_ulong)]


def _gcm(key, nonce, data, tag=None):
    """AES-GCM as Windows itself has it (CNG). Without a tag it encrypts. Gives (the data, the tag), or None if the tag doesn't fit."""
    out, made = ctypes.create_string_buffer(len(data) or 1), ctypes.create_string_buffer(tag or bytes(16), 16)
    if sys.platform == "darwin":  # for the checks there
        work = ctypes.CDLL(None)["CCCryptorGCMOneshot" + ("Decrypt" if tag else "Encrypt")]
        size = ctypes.c_size_t
        problem = work(0, key, size(len(key)), nonce, size(len(nonce)), _MARK, size(len(_MARK)), data, size(len(data)), out, made, size(16))
        return None if problem else (out.raw[:len(data)], made.raw)
    if sys.platform != "win32":
        raise OSError("only Windows can do this")
    crypt, algorithm, held = ctypes.WinDLL("bcrypt"), ctypes.c_void_p(), ctypes.c_void_p()
    for name in ("BCryptOpenAlgorithmProvider", "BCryptSetProperty", "BCryptGenerateSymmetricKey", "BCryptEncrypt", "BCryptDecrypt"):
        crypt[name].restype = ctypes.c_ulong
    ulong, ref = ctypes.c_ulong, ctypes.byref

    def need(status):
        if status:
            raise OSError(f"encryption failed: {status:#x}")
    need(crypt["BCryptOpenAlgorithmProvider"](ref(algorithm), ctypes.c_wchar_p("AES"), None, ulong(0)))
    try:
        mode = ctypes.create_unicode_buffer("ChainingModeGCM")
        need(crypt["BCryptSetProperty"](algorithm, ctypes.c_wchar_p("ChainingMode"), mode, ulong(ctypes.sizeof(mode)), ulong(0)))
        need(crypt["BCryptGenerateSymmetricKey"](algorithm, ref(held), None, ulong(0), key, ulong(len(key)), ulong(0)))
        info, done = _Mode(ctypes.sizeof(_Mode), 1, nonce, len(nonce), _MARK, len(_MARK), ctypes.addressof(made), 16), ulong()
        status = crypt["BCryptDecrypt" if tag else "BCryptEncrypt"](held, data, ulong(len(data)), ref(info), None, ulong(0), out, ulong(len(data)), ref(done), ulong(0))
        if tag and status == 0xC000A002:  # STATUS_AUTH_TAG_MISMATCH
            return None
        need(status)
        return out.raw[:len(data)], made.raw
    finally:
        if held:
            crypt["BCryptDestroyKey"](held)
        crypt["BCryptCloseAlgorithmProvider"](algorithm, ulong(0))


_plain = lambda password: unicodedata.normalize("NFC", password)  # the same letters can be typed as different characters, depending on the computer
_key = lambda password, salt, rounds: hashlib.pbkdf2_hmac("sha256", _plain(password).encode("utf-8", "replace"), salt, rounds, 32)


def problem(password, again):
    return f"Use at least {SHORTEST} characters." if len(_plain(password)) < SHORTEST else "The two passwords aren't the same." if _plain(password) != _plain(again) else None


def seal(data, password):
    salt, nonce = os.urandom(16), os.urandom(12)
    sealed, tag = _gcm(_key(password, salt, ROUNDS), nonce, data)
    return json.dumps({"format": "eris-backup", "version": 1, "rounds": ROUNDS, "salt": base64.b64encode(salt).decode(), "sealed": base64.b64encode(nonce + sealed + tag).decode()}).encode()


def open_(data, password):
    if len(data) >= 30_000_000:
        raise Problem("That file is too big.")
    try:
        found = json.loads(data)
        assert found["format"] == "eris-backup"
        version, rounds, salt, sealed = found["version"], found["rounds"], base64.b64decode(found["salt"], validate=True), base64.b64decode(found["sealed"], validate=True)
    except (ValueError, KeyError, TypeError, AssertionError, RecursionError):
        raise Problem("That isn't a backup from Eris, or it is damaged. Nothing was changed.") from None
    if version != 1:
        raise Problem("That file is from a newer version of Eris. Update first.")
    if type(rounds) is not int or not ROUNDS <= rounds <= 5_000_000 or len(salt) != 16 or len(sealed) < 28:
        raise Problem(_DAMAGED)
    inside = _gcm(_key(password, salt, rounds), sealed[:12], sealed[12:-16], sealed[-16:])
    if not inside:
        raise Problem(_DAMAGED)
    return inside[0]


# What is in it

# The settings that aren't bound to this computer, an account or a permission, and what they are called.
SETTINGS = {"assistantName": "my name", "userName": "your name", "silentPhrase": "phrase for silent mode", "pace": "pace", "manner": "manner", "voiceName": "voice",
            "keepListening": "keep talking", "endSilence": "end after silence", "pause": "wait after you speak", "hold": "how long to hold the key", "orbSize": "size of the orb", "orbColor": "colour of the orb",
            "appearance": "appearance", "quietFrom": "start of quiet hours", "quietTo": "end of quiet hours", "remindDeadlines": "reminders of deadlines", "suggestSkills": "suggesting skills", "showChat": "chat", "liking": "how you like answers"}


def good(key, value):
    """None if it can't be used. Those of the identity are looked at in `portable`."""
    if key in ("keepListening", "remindDeadlines", "suggestSkills", "showChat"):
        return value if isinstance(value, bool) else None
    if key in ("endSilence", "pause", "hold", "orbSize"):
        low, high = settings.RANGES[key]
        return float(value) if isinstance(value, (int, float)) and not isinstance(value, bool) and low <= value <= high else None
    if key == "liking":
        return liking.known([one for one in value if isinstance(one, str)]) or None if isinstance(value, list) else None
    if not isinstance(value, str):
        return None
    fits = {"orbColor": lambda: re.fullmatch(r"([0-9A-Fa-f]{6})?", value), "appearance": lambda: value in ("dark", "light", "system"), "voiceName": lambda: value in [*voices.included(), *voices.added()],
            "quietFrom": lambda: not value or moments.minutes(value) is not None, "quietTo": lambda: not value or moments.minutes(value) is not None}.get(key)
    return value if fits and fits() else None


_current = lambda key: voices.chosen() if key == "voiceName" else settings.get(key)


def pack():
    everything = json.loads(portable.pack(True))
    if memory._is_failing:
        raise Problem("I couldn't read your notes, so I made no backup.")
    home = ntpath.normpath(guard.HOME) + "\\"
    short = lambda path: "~/" + path[len(home):].replace("\\", "/") if path.lower().startswith(home.lower()) else path
    everything["settings"] = {key: value for key in SETTINGS if (value := good(key, _current(key))) is not None}
    everything["pronunciations"] = pronunciation.everything()
    everything["skills"] = [kept.skill.json for kept in forge.everything()]
    everything["workspaces"] = [{"name": item.name, "project": item.project, "at": item.at, "apps": [{"id": app["id"], "name": app["name"], "program": app["program"]} for app in inside["apps"]],
                                 "folders": [short(folder) for folder in inside.get("folders") or ()]} for item in workspaces.everything() if (inside := workspaces.content(item))]  # where windows were belongs to these screens
    everything["decisions"] = [{"name": item.name, "project": item.project, "at": item.at} for item in chronos.everything("decision")]
    data = json.dumps(everything, ensure_ascii=False).encode("utf-8", "replace")
    read(data)  # better no backup than one that can't be restored
    return data


@dataclass
class Found:
    notes: list
    skills: list = field(default_factory=list)
    items: list = field(default_factory=list)
    sounds: dict = field(default_factory=dict)
    settings: dict = field(default_factory=dict)
    left: int = 0  # what can't be used, or is here already
    joined: int = 0  # of the notes: those that go into one that is there

    @property
    def is_empty(self):
        return not (self.notes or self.skills or self.items or self.sounds)

    @property
    def words(self):
        kinds = [item.kind for item in self.items]
        return words([len(self.notes) - self.joined, self.joined, len(self.skills), kinds.count("workspace"), kinds.count("decision"), len(self.sounds), self.left])


def read(data):
    """Only who knows the password could have written the file, but that may be someone else: everything in it is cut to size, like an import."""
    notes, identity = portable.unpack(data)
    everything, found, now = json.loads(data), Found(notes), time.time()
    line = lambda value, most=60: memory.clean(portable._text(value))[:most].strip()

    def listed(key, most):
        all_ = portable._list(everything.get(key))
        if len(all_) > most:
            raise Problem(f"That file holds more than {most} {key}.")
        good_ = [one for one in all_ if isinstance(one, dict)]
        found.left += len(all_) - len(good_)
        return good_

    def item(kind, one, most):
        at = one.get("at")
        return chronos.Item(kind, line(one.get("name"), most), project=line(one.get("project")), at=float(at) if isinstance(at, (int, float)) and not isinstance(at, bool) and 0 <= at <= now else now)

    for one in listed("skills", 1000):
        try:
            found.skills.append(skill.read(json.dumps(one)))
        except skill.Problem:
            found.left += 1
    for one in listed("workspaces", chronos.MOST["workspace"]):
        new = item("workspace", one, 60)
        apps = [{"id": line(app.get("id"), 200), "name": line(app.get("name")), "program": line(app.get("program"), 200)} for app in portable._list(one.get("apps"))[:100] if isinstance(app, dict)]
        apps = [app for app in apps if app["id"] and app["name"]]
        folders = [guard.full(folder) for folder in portable._list(one.get("folders"))[:100] if isinstance(folder, str) and len(folder) < 1000 and re.match(r"~/|[A-Za-z]:\\", folder)]
        folders = list(filter(workspaces._is_ordinary, folders))
        if not new.name or not (apps or folders):
            found.left += 1
            continue
        new.body = json.dumps({"format": 1, "apps": apps, **({"folders": folders} if folders else {})}, ensure_ascii=False)
        found.items.append(new)
    for one in listed("decisions", chronos.MOST["decision"]):
        new = item("decision", one, 1000)
        if new.name:
            found.items.append(new)
        else:
            found.left += 1
    sounds = everything.get("pronunciations")
    for word, sound in sounds.items() if isinstance(sounds, dict) else ():
        word, sound = line(word, 41), line(sound, 61)
        if pronunciation.problem(word, sound) or len(found.sounds) >= pronunciation.MOST:
            found.left += 1
        else:
            found.sounds[word] = sound
    kept = everything.get("settings")
    found.settings = {**identity, **{key: value for key, given in (kept.items() if isinstance(kept, dict) else ()) if (value := good(key, given)) is not None}}
    return found


def news(found):
    """What of it isn't here yet. Nothing that is here gets replaced; settings are only those that differ, for the user to decide."""
    there, names = memory._Batch(memory.everything()), {kept.id for kept in forge.everything()}
    decided, known = {wakeword.words(item.name) for item in chronos.everything("decision")}, {word.lower() for word in pronunciation.everything()}
    new = replace(found, notes=[], skills=[], items=[], sounds={word: sound for word, sound in found.sounds.items() if word.lower() not in known},
                  settings={key: value for key, value in found.settings.items() if _current(key) != value})
    for note in found.notes:
        old = there.find(note.name)
        if not old or note.facts not in old.facts:
            new.notes.append(note)
            new.joined += bool(old)
    for one in found.skills:
        if one.id not in names:
            names.add(one.id)
            new.skills.append(one)
    seen = set()
    for item in found.items:
        said = wakeword.words(item.name)
        if (item.kind, said) not in seen and (not workspaces.problem_with(item.name) if item.kind == "workspace" else said not in decided):
            seen.add((item.kind, said))
            new.items.append(item)
    new.left += sum(len(getattr(found, part)) - len(getattr(new, part)) for part in ("notes", "skills", "items", "sounds"))
    return new


def words(counts):
    """Notes, notes that go into others, skills, workspaces, decisions, pronunciations, and what is left out."""
    kinds = [("new note", "new notes"), ("note with more about something I know", "notes with more about something I know"), ("skill, not approved yet", "skills, not approved yet"), ("workspace", "workspaces"), ("decision", "decisions"), ("pronunciation", "pronunciations")]
    lines, left = [f"• {count} {one if count == 1 else many}" for count, (one, many) in zip(counts, kinds) if count > 0], counts[6]
    them = "it" if left == 1 else "them"
    return ("This would be added:\n" + "\n".join(lines) if lines else "There is nothing new in it.") + (f"\n\nLeft out, because you have {them} already or I can't use {them} here: {left}." if left > 0 else "")


def add(new, file):
    """Adds what `news` found. Returns how many could not be saved."""
    lost, changes = [], []
    activity.change_notes(f"Restore {file}", lambda: lost.append(portable.add(new.notes)))
    lost = sum(lost)
    for one in new.skills:
        if teach.clash(one):
            one.phrases = []
        lost += not forge.save(one, "imported", False)
    for item in new.items:
        if chronos.keep(item):
            lost += 1
        else:
            changes.append([item.id, None, asdict(item)])
    if changes:
        activity.add(f"Restore {file}", "Restored workspaces and decisions", str(len(changes)), level=2, taking_back=activity.Undo({}, items=changes))
        workspaces.on_change()
    lost += sum(bool(pronunciation.add(word, sound)) for word, sound in new.sounds.items())
    if new.skills:
        activity.add(f"Restore {file}", "Restored skills, not approved yet", ", ".join(one.name for one in new.skills))
    return lost


def check():
    import kept as keeping, tempfile
    from pathlib import Path
    from unittest import mock
    from memory import Note
    with tempfile.TemporaryDirectory() as place, memory._empty(Path(place, "one")), mock.patch.object(settings, "folder", Path(place)), mock.patch.object(chronos, "on_change", lambda: None), \
            mock.patch.object(forge, "on_change", lambda: None), mock.patch.object(workspaces, "on_change", lambda: None), mock.patch.object(workspaces, "_is_ordinary", lambda path: ".ssh" not in path), \
            mock.patch.dict(settings._values, pronunciations={}):
        try:
            memory.save(Note("Party", facts="Zebedee.", sources=["user"], kind="event", date="2027-03-01", is_private=True))
            forge.save(skill.Skill("Movie time", [skill.Step("say", "Enjoy")], phrases=["movie time"]), "ai", True)
            podcast = guard.full("~/Podcast")
            assert workspaces.keep(chronos.Item("workspace", "Podcast"), {"format": 1, "apps": [{"id": "notes", "name": "Notes", "program": "notes"}], "folders": [podcast]}) is None
            assert chronos.keep(chronos.Item("decision", "Use blue")) is None and pronunciation.add("Nguyen", "Win") is None
            data = pack()
            sealed = seal(data, "correct horse é")
            assert b'"~/Podcast"' in data and b"Zebedee" not in sealed and sealed != seal(data, "correct horse é") and open_(sealed, "correct horse e\u0301") == data
            assert news(read(data)).is_empty  # all of it is here
            assert memory.forget_everything() and chronos.delete([item.id for item in chronos.everything()])
            forge.delete(forge.everything()[0].id)
            pronunciation.remove("Nguyen")
            new = news(read(data))
            assert new.words == words([1, 0, 1, 1, 1, 1, 0]) and add(new, "a") == 0, new
            party = memory.everything()[0]
            assert party.is_private and party.date == "2027-03-01" and "user" not in party.sources and pronunciation.everything() == {"Nguyen": "Win"}
            assert [one.is_approved for one in forge.everything()] == [False] and workspaces.content(workspaces.everything()[0])["folders"] == [podcast]
            assert keeping.take_back([[item.id, None, asdict(item)] for item in chronos.everything()]) is None and not chronos.everything()
        finally:
            chronos.close()
            forge.close()


def check_shared(folder):
    """What both systems have to treat alike."""
    from unittest import mock
    cases, file = json.loads((folder / "evolution.json").read_text("utf-8"))["backup"], (folder / "everything.erisbackup").read_bytes()
    one = cases["one"]
    with mock.patch.object(workspaces, "_is_ordinary", lambda path: ".ssh" not in path):
        found = read(open_(file, one["password"]))
    assert ([n.name for n in found.notes], [s.name for s in found.skills], [i.name for i in found.items], sorted(found.sounds), found.left) == (one["notes"], one["skills"], one["items"], one["sounds"], one["left"]), found
    broken = [(file[:i] + bytes([file[i] ^ 1]) + file[i + 1:], one["password"]) for i in range(5, len(file), 397)]
    for data, password in [*broken, (file[:-9], one["password"]), (b"[]", one["password"]), (file, one["password"] + "x")]:
        try:
            open_(data, password)
        except Problem:
            continue
        raise AssertionError("a damaged backup was opened")
    for first, second, wanted in cases["passwords"]:
        assert (problem(first, second) or "") == wanted, first
    for counts, wanted in cases["words"]:
        assert words(counts) == wanted, words(counts)
    for key, value, is_good in cases["settings"]:
        assert (good(key, value) is not None) == is_good, (key, value)

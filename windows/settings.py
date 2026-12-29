"""Everything the user can change. Read when needed, so changes apply to the next request."""
import json, os, sys
from pathlib import Path

folder = Path(os.environ.get("LOCALAPPDATA") or Path.home() / ".local/share") / "Eris"
_file = folder / "settings.json"

def gigabytes():
    """Of memory in this PC."""
    if sys.platform != "win32":
        return 16
    import ctypes
    class Status(ctypes.Structure):
        _fields_ = [("size", ctypes.c_ulong), ("load", ctypes.c_ulong), *((name, ctypes.c_ulonglong) for name in ("total", "free", "a", "b", "c", "d", "e"))]
    status = Status(size=ctypes.sizeof(Status))
    return round(status.total / 2 ** 30) if ctypes.windll.kernel32.GlobalMemoryStatusEx(ctypes.byref(status)) else 16


# The best one that fits next to everything else.
LOCAL_MODEL = "gpt-oss:20b" if gigabytes() >= 15 else "qwen3:4b"  # a part of it can belong to the graphics


DEFAULTS = {
    "onboarded": False, "tourOpen": False, "tourDone": [], "assistantName": "Eris", "userName": "",
    "voice": "lily", "voiceName": "", "pace": 1.05, "manner": "butler", "ownManner": "", "pronunciations": {}, "liking": [],
    "mode": "balanced", "provider": "claude", "claudeModel": "sonnet", "chatgptModel": "", "localModel": LOCAL_MODEL, "backup": "", "keepPrivate": True,
    "customModel": "", "serviceAddress": "", "serviceKey": "", "connectionKeys": {}, "servicePriceIn": "", "servicePriceOut": "", "coder": "", "researcher": "", "writer": "",
    "effort": "low", "keepListening": True,
    # Silence that ends the conversation, silence that ends a sentence, and how long to hold the key.
    "endSilence": 6.0, "pause": 1.5, "hold": 2.0,
    # heardAs: other spellings the recogniser gives for the name, learned from "Teach".
    # interrupt: calling the name, or "stop", also works while it is talking. Off, because without headphones it hears itself.
    "microphone": "", "wakeWord": False, "interrupt": False, "heardAs": [], "heardFor": "",
    # The pop-up: a colour as six hex digits, or empty for the original ones, and a place from the bottom left (0, 0)
    # to the top right (1, 1) of the screen.
    "orbSize": 0.75, "orbColor": "", "appearance": "dark", "orbX": 0.5, "orbY": 0.3,
    "remember": True, "saveTalks": True, "keepDays": 0, "excludedApps": [], "indexedFolders": [], "seenAt": 0.0, "readCalendar": False, "readMail": False, "findUpdates": True, "suggestSkills": True, "proactive": "off", "quietFrom": "", "quietTo": "", "mutedKinds": [], "notNow": {}, "briefMorning": False, "briefMail": False, "briefedOn": "",
    "remindDeadlines": False, "remindedUntil": 0.0, "remindedOf": {}, "showChat": True, "showSettings": False,
    # Answers as text at the top of the screen, never spoken; the phrase that switches it; and where its button sits.
    "reachKey": "", "notify": False,  # the shortcut that opens the search from every app; notifications of Windows
    "silentMode": False, "silentPhrase": "", "silentX": 1.0, "silentY": 0.6, "silentScreen": "",
}
# How much Eris may do at the same time, and how long it keeps things ready: requests at once, and the seconds without use until the voice,
# the speech recognition and the connected AI leave. What needs the user's OK is the same in every mode.
# longest: tokens a conversation may hold. Then it goes on in a new one, which starts with the last things said: every request carries all of it.
# budget: new tokens a request may use before the user is asked whether to go on. A deep dive may use four times as many.
MODES = {
    "eco": {"longest": 40_000, "budget": 80_000, "requests": 1, "voice": 60, "speech": 60, "ai": 120,
            "refusal": "I'm in Eco mode, so I do one thing at a time. Let me finish first, or say “stop”.",
            "note": "Saves battery and memory. One request at a time, no helpers in deep dives, a calmer orb, and the voice leaves after a quiet minute."},
    "balanced": {"longest": 90_000, "budget": 300_000, "requests": 4, "voice": 600, "speech": 600, "ai": 15 * 60,
                 "refusal": "I've already got four things on the go. Let me finish one first.",
                 "note": "Up to four requests at once. The voice loads when you talk and leaves after ten quiet minutes."},
    "performance": {"longest": 200_000, "budget": float("inf"), "requests": 6, "voice": float("inf"), "speech": float("inf"), "ai": 15 * 60,
                    "refusal": "I've already got six things on the go. Let me finish one first.",
                    "note": "Up to six requests at once. The voice and the speech recognition stay loaded, so answers start sooner, but that takes over half a gigabyte of memory."},
}
RANGES = {"pace": (0.5, 2), "endSilence": (1, 60), "pause": (0.3, 10), "hold": (0.3, 10), "orbSize": (0.2, 2), "orbX": (0, 1), "orbY": (0, 1),
          "silentX": (0, 1), "silentY": (0, 1), "seenAt": (0, 1e11), "remindedUntil": (0, 1e11)}


def _valid(key, value):
    """A damaged setting goes back to its default."""
    default = DEFAULTS[key]
    if key == "mode":
        return value if isinstance(value, str) and value in MODES else default
    if isinstance(default, float):
        low, high = RANGES[key]
        is_number = isinstance(value, (int, float)) and not isinstance(value, bool)
        return float(value) if is_number and low <= value <= high else default
    if isinstance(default, list):
        return [v for v in value if isinstance(v, str)] if isinstance(value, list) else []
    return value if isinstance(value, type(default)) else default


def _load():
    try:
        saved = json.loads(_file.read_text("utf-8"))
        return {key: _valid(key, saved.get(key)) for key in DEFAULTS}
    except (OSError, ValueError, AttributeError):
        return {key: _valid(key, None) for key in DEFAULTS}


_values = _load()
_changed = False


def get(key):
    value = _values[key]
    return value.strip() if isinstance(value, str) else value


def mode():
    return MODES.get(get("mode"), MODES["balanced"])


def put(key, value):
    global _changed
    _values[key], _changed = value, True


def flush():
    """Saves any changes. Called every second, because a dragged slider changes far more often than that."""
    global _changed
    if not _changed:
        return
    try:
        folder.mkdir(parents=True, exist_ok=True)
        draft = _file.with_suffix(".tmp")  # a crash halfway must not lose the settings
        draft.write_text(json.dumps(_values, indent=2), "utf-8")
        os.replace(draft, _file)
        _changed = False
    except OSError:
        pass  # a virus scanner may hold the file for a moment; the next call tries again


def name():
    return get("assistantName") or "Eris"


def heard_as():
    """Spellings learned from "Teach". They belong to the name that was taught, so a new name starts without them."""
    return get("heardAs") if get("heardFor") in ("", name().lower()) else []


def learn(spelling):
    put("heardAs", [*heard_as(), spelling])
    put("heardFor", name().lower())

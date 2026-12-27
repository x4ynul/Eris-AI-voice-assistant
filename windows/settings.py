"""Everything the user can change. Read when needed, so changes apply to the next request."""
import json, os
from pathlib import Path

folder = Path(os.environ.get("LOCALAPPDATA") or Path.home() / ".local/share") / "Eris"
_file = folder / "settings.json"

DEFAULTS = {
    "onboarded": False, "assistantName": "Eris", "userName": "",
    "voice": "lily", "pace": 1.05,
    "provider": "claude", "claudeModel": "sonnet", "chatgptModel": "", "localModel": "gpt-oss:20b",
    "effort": "low", "keepListening": True,
    # Silence that ends the conversation, silence that ends a sentence, and how long to hold the key.
    "endSilence": 6.0, "pause": 1.5, "hold": 2.0,
    # heardAs: other spellings the recogniser gives for the name, learned from "Teach".
    # interrupt: calling the name, or "stop", also works while it is talking. Off, because without headphones it hears itself.
    "wakeWord": False, "interrupt": False, "heardAs": [], "heardFor": "",
    # The pop-up: a colour as six hex digits, or empty for the original ones, and a place from the bottom left (0, 0)
    # to the top right (1, 1) of the screen.
    "orbSize": 0.75, "orbColor": "", "orbX": 0.5, "orbY": 0.3,
    "remember": True, "saveTalks": True, "readCalendar": False, "readMail": False, "findUpdates": True, "showChat": True, "showSettings": False,
    # Answers as text at the top of the screen, never spoken; the phrase that switches it; and where its button sits.
    "silentMode": False, "silentPhrase": "", "silentX": 1.0, "silentY": 0.6, "silentScreen": "",
}
RANGES = {"pace": (0.5, 2), "endSilence": (1, 60), "pause": (0.3, 10), "hold": (0.3, 10), "orbSize": (0.2, 2), "orbX": (0, 1), "orbY": (0, 1),
          "silentX": (0, 1), "silentY": (0, 1)}


def _valid(key, value):
    """A damaged setting goes back to its default."""
    default = DEFAULTS[key]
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

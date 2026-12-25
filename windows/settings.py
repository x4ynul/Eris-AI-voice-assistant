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
    "wakeWord": False, "heardAs": [],
}


def _load():
    try:
        saved = json.loads(_file.read_text("utf-8"))
        return {k: saved[k] if isinstance(saved.get(k), type(v)) else v for k, v in DEFAULTS.items()}
    except (OSError, ValueError, AttributeError):
        return dict(DEFAULTS)


_values = _load()


def get(key):
    value = _values[key]
    return value.strip() if isinstance(value, str) else value


def put(key, value):
    _values[key] = value
    folder.mkdir(parents=True, exist_ok=True)
    draft = _file.with_suffix(".tmp")  # a crash halfway must not lose the settings
    draft.write_text(json.dumps(_values, indent=2), "utf-8")
    os.replace(draft, _file)


def name():
    return get("assistantName") or "Eris"

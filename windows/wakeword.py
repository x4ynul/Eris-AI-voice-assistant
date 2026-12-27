"""Finds the assistant's name in a sentence."""
import re, unicodedata
import settings

# "Eris" is rare enough that recognisers often write a word that sounds the same.
SOUNDS_LIKE_ERIS = ["aris", "ares", "iris", "arris", "erris", "eres", "heiress", "heris", "airis"]


def words(text):
    plain = "".join(c for c in unicodedata.normalize("NFKD", text.lower()) if not unicodedata.combining(c))  # "Zoë" is heard as "Zoe"
    return " ".join(re.findall(r"[^\W_]+", re.sub(r"['’]s\b", "", plain)))


def _spellings(name, learned):
    name = settings.name() if name is None else name
    undotted, name = words(name.replace(".", "")), words(name)  # "J.A.R.V.I.S." is heard as "Jarvis"
    learned = settings.heard_as() if learned is None else learned
    return [s for s in [name, undotted, *(SOUNDS_LIKE_ERIS if name == "eris" else []), *map(words, learned)] if s]


def is_in(text, name=None, learned=None):
    padded = f" {words(text)} "
    return any(f" {s} " in padded for s in _spellings(name, learned))


def remainder(text, name=None, learned=None):
    """What was said besides the name: "Eris, stop that" gives "stop that"."""
    rest = f" {words(text)} "
    for spelling in _spellings(name, learned):
        rest = rest.replace(f" {spelling} ", " ")
    return rest.strip()


def is_all(text, name=None, learned=None):
    """True for just "Eris" or "hey Eris", with nothing asked yet."""
    return is_in(text, name, learned) and set(remainder(text, name, learned).split()) <= {
        "hey", "hi", "hello", "ok", "okay", "oh", "um"}


# Requests the app answers itself instead of asking the AI.
QUIET = {"stop", "stop talking", "be quiet", "quiet", "shush", "shut up", "enough", "that enough", "thats enough", "never mind",
         "nevermind", "forget it", "stop speaking"}


def halt(text, name=None, learned=None):
    """("quiet", "") to stop talking, or ("cancel", words) to give up on a task; the words say which, or are empty for the
    latest. None for anything else."""
    said = [w for w in remainder(text, name, learned).split() if w not in ("please", "hey", "ok", "okay", "just", "now")]
    if " ".join(said) in QUIET:
        return "quiet", ""
    if said and said[0] in ("cancel", "stop"):
        fillers = ("the", "my", "that", "this", "it", "task", "job", "request", "background", "working", "on")
        return "cancel", " ".join(w for w in said[1:] if w not in fillers)
    return None

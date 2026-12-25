"""Finds the assistant's name in a sentence."""
import re
import settings

# "Eris" is rare enough that recognisers often write a word that sounds the same.
SOUNDS_LIKE_ERIS = ["aris", "ares", "iris", "arris", "erris", "eres", "heiress", "heris", "airis"]


def words(text):
    return " ".join(re.findall(r"[^\W_]+", re.sub(r"['’]s\b", "", text.lower())))


def _spellings(name, learned):
    name = words(settings.name() if name is None else name)
    learned = settings.get("heardAs") if learned is None else learned
    return [s for s in [name, *(SOUNDS_LIKE_ERIS if name == "eris" else []), *map(words, learned)] if s]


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

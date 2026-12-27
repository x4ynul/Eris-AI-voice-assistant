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


# What recognisers make of "Eris" at the start of a sentence. These are ordinary words, so they only count when a command
# follows: "where is scroll down" is no normal English, "where is my phone" is.
OPENS_LIKE_ERIS = {"where is", "here is", "hey siri", "a race", "play race", "paris", "harris", "arist", "eric", "aries", "nearest",
                   "erase", "eros", "ferris", "terrace"}
PEOPLE_AND_PLACES = {"eric", "harris", "paris"}  # "Eric, can you pass the salt" is not for the assistant
COMMANDS = set("""open close scroll play pause stop set go build make create write show tell please find search turn click press type run
    start launch quit switch move delete send read check give remind add put take increase decrease lower raise mute unmute skip hide
    minimise minimize maximise maximize zoom copy paste save undo explain summarise summarize translate look get help cancel
    refresh""".split())
QUESTIONS = {"what", "who", "how", "why", "when"}


def corrected(text, name=None, learned=None):
    """Puts the name back where the recogniser wrote something like it: "Where is scroll down" gives "Eris, scroll down".
    Only for a sentence that may be calling the assistant: "Erase call history" has to stay as it is anywhere else."""
    name = settings.name() if name is None else name
    if words(name) != "eris" or is_in(text, name, learned):
        return text
    said = text.split()
    plain = [words(word) for word in said]
    for length in (2, 1):
        opening, rest = " ".join(plain[:length]), " ".join(said[length:])
        if len(said) <= length or opening not in OPENS_LIKE_ERIS:
            continue
        following = [*plain[length].split(), ""][0]
        is_question = " ".join(plain[length:length + 2]) in ("can you", "could you", "would you", "will you") or (
            following in QUESTIONS and not opening.endswith(" is"))
        if (following in COMMANDS or is_question and opening not in PEOPLE_AND_PLACES
                or not rest.lower().startswith("the ") and wants_silence(rest, name=name, learned=learned) is not None):
            return f"{name}, {rest}"
    return text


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


# Silent mode

_ASK = "(?:(?:can|could|will|would) you (?:please )?|lets |let s |i want (?:you to |to )?|i need |i d like (?:you to |to )?)?"
_MORE = "|start|open|use|set|(?:switch|change)(?: over| back)? (?:in)?to|put yourself (?:in|into|on)|get into"
_LESS = "|end|quit|close|cancel|remove|no more|(?:im|i m|i am) done with|(?:get|come|switch)(?: back)? (?:out of|from)"


def wants_silence(text, phrase=None, name=None, learned=None):
    """True for "Eris, turn on silent mode", False for "leave silent mode", None for anything else.
    The user can choose a phrase of their own; "silent mode" always works too."""
    def plain(text):
        text = re.sub(r"\b(?:silent|silence|silently) ?(?:mode|mood|mod|moat)\b", "silent mode", remainder(text, name, learned))
        return re.sub(r"^(?:(?:please|hey|ok|okay|now|just) )+|(?: (?:please|now|right now|again|thanks|thank you|for me))+$", "", text)
    said, own = plain(text), plain(silent_phrase() if phrase is None else phrase)
    # Whole sentences only, so that "what is silent mode" and "put my phone in silent mode" reach the AI.
    matches = lambda pattern: re.fullmatch(pattern, said)
    # Verbs such as "open" and "close" are left out for the user's own phrase: with "notes", "open notes" means the app.
    for phrase, more, less, the in [(own, "", "", ""), ("silent mode", _MORE, _LESS, "(?:the |your )?")]:
        if not phrase:
            continue
        # "of" is how "off" is often heard.
        if matches(f"{_ASK}(?:(?:turn|switch|shut)(?: back)? (?:off|of)|exit(?: from)?|leave|stop|disable|deactivate{less}) {the}{phrase}"
                   f"|{_ASK}(?:turn|switch|shut) {the}{phrase}(?: back)? (?:off|of)|{phrase} off"):
            return False
        if matches("(?:can|could|will|would) you use .*"):
            continue  # a question
        if matches(f"{_ASK}(?:(?:(?:turn|switch)(?: back)? on|go(?: back)?(?: in| into| to)?|enter|activate|enable{more}) )?{the}{phrase}"
                   f"|{_ASK}(?:turn|switch) {the}{phrase}(?: back)? on|{phrase} on"):
            return True
    return True if said == "go silent" else None


EVERYDAY = set("""on off of out in to the a you i me it my and is yes yeah no hello hi hey ok okay thanks thank now again back exit leave
    enter end enable disable text talk speak work good great right sure deep dive
    music song songs video light lights lamp wifi bluetooth volume brightness screen display sound camera tv television alarm timer
    heating fan computer pc laptop next previous last up down call mum mom dad""".split()) | COMMANDS | QUESTIONS


def is_good_phrase(phrase):
    """Whether it can switch silent mode both on and off without taking the place of something people say anyway."""
    said = words(phrase)
    return (len(said) >= 3 and not halt(said) and not set(said.split()) <= EVERYDAY and wants_silence(said, said) is True
            and wants_silence(f"turn off {said}", said) is False and wants_silence(f"{said} off", said) is False
            and wants_silence("turn off silent mode", said) is False)


def silent_phrase():
    phrase = words(settings.get("silentPhrase"))
    return phrase if is_good_phrase(phrase) else "silent mode"

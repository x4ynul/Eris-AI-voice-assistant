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


def is_called(text, is_final, name=None, learned=None):
    """Whether a sentence calls the assistant. The real name counts anywhere. A word that only sounds like it counts at the start,
    or at the end once the sentence is over: "I gave it to Iris yesterday" is about someone else."""
    name = settings.name() if name is None else name
    learned = settings.heard_as() if learned is None else learned
    said, own = words(text), [words(name), words(name.replace(".", "")), *map(words, learned)]
    if any(o and f" {o} " in f" {said} " for o in own):
        return True
    if words(name) != "eris":
        return False
    heard = words(re.sub(r"['’]s\b", " s", text))  # "Iris's car" is about someone else
    start = re.sub(r"^((hey|hi|hello|ok|okay|oh|um|so|please|now|alright|right|well|there) )+", "", heard)
    for alike in SOUNDS_LIKE_ERIS:
        if start == alike:
            return True
        # "What's the time, Iris?" but not "I love Iris".
        if is_final and heard.endswith(" " + alike) and heard.split()[0] in COMMANDS | QUESTIONS | {"can", "could", "would", "is", "are", "where"}:
            return True
        if not start.startswith(alike + " "):
            continue
        after = start[len(alike) + 1:].split()
        if after[0] in ("is", "was", "has", "had", "will", "are", "were", "won", "does", "did"):  # "Iris, is it raining" but not "Iris is coming"
            return len(after) > 1 and after[1] in ("it", "there", "this", "that", "my", "the", "you", "he", "she", "they", "we", "i", "any", "anyone")
        return after[0] not in ("s", "and", "or", "of", "to", "from", "with", "said", "says", "told", "called", "went", "came", "wants", "likes",
                                "loves", "flowers", "would")
    return False


# What recognisers make of "Eris" at the start of a sentence. These are ordinary words, so they only count when a command
# follows: "where is scroll down" is no normal English, "where is my phone" is.
OPENS_LIKE_ERIS = {"where is", "here is", "hey siri", "a race", "play race", "arist", "aries", "nearest", "erase", "eros", "ferris", "terrace"}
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
        if (following in COMMANDS or is_question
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
    return is_in(text, name, learned) and all(word in {"hey", "hi", "hello", "ok", "okay", "oh", "um"} or is_in(word, name, learned)
                                              for word in remainder(text, name, learned).split())


# Requests the app answers itself instead of asking the AI.
QUIET = {"stop talking", "be quiet", "quiet", "shush", "shut up", "enough", "that enough", "thats enough", "never mind",
         "nevermind", "forget it", "stop speaking", "hold on", "wait"}
EVERYTHING = re.compile(r"((wait|no|can you|could you|i said) )*((stop|abort|halt)( (it|working|right|here|stop|abort))*"
                        r"|(stop|abort|cancel|end|kill)( doing)? (everything|it all|all)( (of|the|my|it|that|them|this|tasks?|jobs?|work|background"
                        r"|running|you re doing|you are doing|in|right))*)")


def halt(text, name=None, learned=None):
    """("everything", "") to stop all work, ("quiet", "") to stop talking, or ("cancel", words) to give up on a task; the words
    say which, or are empty for the latest. None for anything else."""
    said = [w for w in remainder(text, name, learned).split() if w not in ("please", "hey", "ok", "okay", "just", "now")]
    if EVERYTHING.fullmatch(" ".join(said)):
        return "everything", ""
    if " ".join(said) in QUIET:
        return "quiet", ""
    if said and said[0] in ("cancel", "stop"):
        fillers = ("the", "my", "that", "this", "it", "task", "job", "request", "background", "working", "on")
        return "cancel", " ".join(w for w in said[1:] if w not in fillers)
    return None


# Talking over the assistant

STOPS = ["stop", "stop it", "stop that", "stop talking", "stop speaking", "be quiet", "quiet", "shush", "shut up", "enough", "that enough",
         "hold on", "wait", "never mind"]
FILLERS = set("ok okay no please wait hey oh just now right alright thanks stop can you".split())


def interruption(text, saying, is_final=False, name=None, learned=None):
    """The place of the first word that was meant for the assistant, or None. The microphone still catches its own voice,
    so a word only counts if the assistant isn't saying it itself."""
    shown = text.split()
    heard, own = [words(w) for w in shown], words(saying)

    def opening(end):
        """Where the user's own words begin: after the last two words in a row that the assistant said."""
        first = max((i + 1 for i in range(1, end) if f" {heard[i - 1]} {heard[i]} " in f" {own} "), default=0)
        return end if all(w in own.split() for w in heard[first:end]) else first

    # While it says its name, or a word that sounds like it, the name could be its own.
    if not is_in(saying, name, learned):
        spellings = _spellings(name, learned)
        for i in range(len(heard)):
            if any(i + n <= len(heard) and " ".join(heard[i:i + n]) in spellings for n in (1, 2, 3)):
                first = opening(i)
                if is_called(" ".join(shown[first:]), is_final, name, learned):
                    return first
        if corrected(text, name, learned) != text:
            return 0
    # "Stop" alone is enough, but "the next bus stop" and "they didn't stop" are not for the assistant.
    for stop in sorted(STOPS, key=len, reverse=True):
        end = len(heard) - len(stop.split())
        if f" {stop} " not in f" {own} " and end >= 0 and " ".join(heard[end:]) == stop and set(heard[opening(end):end]) <= FILLERS:
            return end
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

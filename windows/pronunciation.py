"""How words are to sound: "say Nguyen as Win". Only for what is spoken; text stays as it is.
The same as in Sources/Pronunciation.swift; both have to pass "voice" in tests/presence.json."""
import json, re, unicodedata
from pathlib import Path
import privacy, settings

MOST = 200


def everything():
    return {word: sound for word, sound in settings.get("pronunciations").items() if isinstance(sound, str)}


# Speaking

def _plain(letter):
    return "".join(c for c in unicodedata.normalize("NFD", letter) if not unicodedata.combining(c)).lower()


def _forms(text):
    """As written, without capitals, and without accents too."""
    text = text.replace("’", "'")
    return list(text), [c.lower() for c in text], [_plain(c) for c in text]


def applied(text, words=None):
    words = everything() if words is None else words
    if not words:
        return text
    text, ready = unicodedata.normalize("NFC", text), []
    for word, sound in words.items():
        word = unicodedata.normalize("NFC", word)
        own = _forms(word)
        # "US" is not "us", and "résumé" is not "resume". But "Nguyen" is also "Nguyễn".
        form = 0 if len(word) > 1 and word.isupper() else 1 if own[1] != own[2] else 2
        ready.append((own[form], form, sound))
    ready.sort(key=lambda one: (-len(one[0]), one[1], one[0]))
    said, spoken, i = _forms(text), "", 0
    is_part = lambda i: 0 <= i < len(text) and text[i].isalnum()
    while i < len(text):
        for word, form, sound in ready:
            end = i + len(word)
            if said[form][i:end] == word and not (is_part(i - 1) and is_part(i)) and not (is_part(end - 1) and is_part(end)):
                spoken, i = spoken + sound, end
                break
        else:
            spoken, i = spoken + text[i], i + 1
    return spoken


# Understanding

_NOT_WORDS = set("it that this these those them him her something anything everything nothing hello hi hey goodbye goodnight bye good merry happy thanks thank sorry yes no please welcome cheers "
                 "congratulations what whatever how the a an each every all words names numbers my your his our their out".split())
_NOT_SOUNDS = set("a an the if it you your my his her our their they we he she i though well usual planned before always soon loud long much many fast slow quick clear often part requested possible "
                  "this that in to at is british american english german french spanish italian".split())


def _bare(words):
    word = re.sub(r"^(?:the )?(?:word|name) ", "", words, flags=re.I).strip(" \"“”'‘’")
    return {"my name": settings.get("userName"), "your name": settings.name()}.get(word.lower(), word)


def wish(text, words=None):
    """(word, sound), (word, None) to forget it, or None."""
    import teach
    raw = teach.plain(text)
    if found := re.fullmatch(r"(?:forget|delete|remove) (?:how (?:to|you|i) (?:say|pronounce)|the pronunciation (?:of|for)) (.+)|(?:say|pronounce) (.+?) (?:normally|the normal way|your (?:own )?way)(?: again)?", raw, re.I):
        word = _bare(found[1] or found[2]).lower()
        return next(((one, None) for one in (everything() if words is None else words) if one.lower() == word), None)  # else it is about something else
    found = re.fullmatch(r"(say|pronounce) ([^,;:\n]+?) (as|like) ([^,;:\n]+)", raw, re.I)
    if not found:
        return None
    word, sound, is_say = _bare(found[2]), _bare(found[4]), found[1].lower() == "say"
    parts, sounds = word.split(), sound.lower().split()
    if not (1 <= len(parts) <= (2 if is_say else 3) and 1 <= len(sounds) <= 4 and len(word) <= 40 and len(sound) <= 60 and word.lower() != sound.lower()
            and any(c.isalnum() for c in word) and any(c.isalpha() for c in sound)
            and parts[0].lower() not in _NOT_WORDS and sounds[0] not in _NOT_SOUNDS and not {"as", "if", "and", "or", "than", "in", "people"} & set(sounds)):
        return None
    # "Say" means a lot else: "say cheese like Tom", "say grace as quickly as you can".
    if is_say and (found[3].lower() != "as" or sounds[0].endswith("ly") and sound[0].islower()
                   or not (all(any(c.isupper() for c in part) for part in parts) or len(parts) == len(sounds) == 1)
                   or len(sounds) > len(parts) and word[0].lower() != sounds[0][0] and all(part[0].isupper() for part in sound.split())):  # "say Luke as Darth Vader" is a role
        return None
    return word, sound


def reply(text):
    """None if it is about something else."""
    found = wish(text)
    if not found:
        return None
    word, sound = found
    if sound is None:
        remove(word)
        return f"All right, I say {word} my own way again."
    if privacy.is_on:
        return "In a private session I keep nothing, so not this either. You can add it yourself in the settings, under Voice."
    return add(word, sound) or f"{word}. I'll say it like that from now on. In text it stays as it is."


# Changing

def problem(word, sound):
    from speaker import is_speakable
    if not any(c.isalnum() for c in word) or len(word) > 40 or len(sound) > 60:
        return "That is too long, or not a word."
    if not any(c.isalpha() for c in sound) or not is_speakable(sound):
        return "Write how it sounds in English letters. My voice knows no others."
    return None


def add(word, sound):
    """What is wrong, or None."""
    word, sound = " ".join(word.split()), " ".join(sound.split())
    if wrong := problem(word, sound):
        return wrong
    kept = {one: how for one, how in everything().items() if one.lower() != word.lower()}
    if len(kept) >= MOST:
        return f"I know {MOST} words already. Remove one in the settings first, under Voice."
    settings.put("pronunciations", {**kept, word: sound})
    return None


def remove(word):
    settings.put("pronunciations", {one: how for one, how in everything().items() if one != word})


def check():
    from unittest import mock
    kept = {"pronunciations": {}}
    with mock.patch.object(settings, "get", lambda key: kept.get(key, "")), mock.patch.object(settings, "put", kept.__setitem__), mock.patch.object(privacy, "is_on", False):
        assert reply("say Nguyen as Win").startswith("Nguyen.") and reply("say NGUYEN as New Win") and everything() == {"NGUYEN": "New Win"}
        assert add("Anna", "アンナ") and add("?", "what") and add("a" * 41, "a") and len(everything()) == 1
        privacy.is_on = True
        assert "private" in reply("say GIF as jif") and len(everything()) == 1
        assert reply("forget how to say nguyen") and not everything() and reply("say hello") is None
        kept["pronunciations"] = {f"word{i}": "x" for i in range(MOST)}
        assert add("one more", "x") and add("word1", "y") is None and len(everything()) == MOST


def check_shared(file):
    cases = json.loads(Path(file).read_text("utf-8"))["voice"]
    for text, wanted in cases["spoken"]:
        assert applied(text, cases["list"]) == wanted, (text, applied(text, cases["list"]))
    for text, *wanted in cases["wishes"]:
        assert wish(text, cases["list"]) == (wanted[0], wanted[1] if len(wanted) == 2 else None), (text, wish(text, cases["list"]))
    for text in cases["others"]:
        assert wish(text, cases["list"]) is None, (text, wish(text, cases["list"]))
    print("voice passed")

"""Finds the notes whose words fit a request, with the search that SQLite brings along, and keeps the notes in order: without an AI
and without losing anything, because what is replaced stays in the note's past. The same as Recall.swift; tests/recall.json is for both."""
import re, sqlite3
import privacy, wakeword

_SMALL = set("""
a about after again all also am an and any are as at be because been before but by can could d did do does doing done don down for from get give go had has have he hello help her here hers hey hi him his how i if in into is it its just know let like ll look make may me more most much my need new no not now of off ok okay on one only or our out over please put re s say see she should so some still sure t take tell than thank thanks that the their them then there these they thing think this those to today too up us use ve very want was way we well went were what when where which while who whose why will with would yes yet you your
""".split())
_indexed = None  # the database, and the notes that its index in memory is about


def terms(words):
    return list(dict.fromkeys(w for w in wakeword.words(words).split() if len(w) > 1 and w not in _SMALL))[:24]


def search(words, notes, database, strength):
    """The best first. What has faded counts less, but is still found if nothing else fits."""
    global _indexed
    wanted = terms(words)
    if not wanted or not notes:
        return []
    if not _indexed or _indexed[0] is not database or _indexed[1] != notes:
        database.execute("pragma temp_store = memory")  # so that nothing private gets onto the disk
        database.execute("create virtual table if not exists temp.words using fts5(key unindexed, name, also, facts, tokenize = 'porter unicode61 remove_diacritics 2')")
        database.execute("begin")
        try:
            database.execute("delete from temp.words")
            database.executemany("insert into temp.words values (?, ?, ?, ?)", [(n.key, f"{n.name} {n.project}", " ".join(n.also), n.facts) for n in notes])
            database.execute("commit")
        except sqlite3.Error:
            database.execute("rollback")
            raise
        _indexed = database, list(notes)
    known = {note.key: note for note in notes}
    rows = database.execute("select key, bm25(words, 0, 6, 5, 1) from temp.words where words match ? order by 2 limit 20", (" OR ".join(f'"{w}"' for w in wanted),))
    found = sorted(((-rank * (0.5 + strength(known[key]) / 2), known[key]) for key, rank in rows), key=lambda one: -one[0])
    return [note for score, note in found if score >= found[0][0] * 0.35]


NOT = set("not no never t dont cannot without nothing nobody none neither nor".split())  # a "not" that is gone turns it around


def words(text):
    """As they are compared: without plurals, and "doesn't" like "don't"."""
    return ["don" if w == "doesn" else w[:-1] if len(w) > 3 and w.endswith("s") else w for w in wakeword.words(text).split()]


def sentences(facts):
    return [s.strip() for s in re.sub(r"([.!?])\s+", r"\1\n", facts).split("\n") if s.strip()]


def is_known(new, facts):
    """Whether the facts say exactly that already. A longer sentence may mean something else: "her son is allergic to nuts"."""
    bare = lambda line: line.lower().strip(".!? ")
    old = {bare(line) for line in sentences(facts) + facts.split("\n")}
    return all(bare(line) in old for line in sentences(new))


# What can only have one value at a time, such as where someone lives, and that value.
_SINGLE = re.compile(r"^(?:(?:the )?user (?:s )?|he |she |it |they |i )?(?:(?:now |currently )?(?P<verb>live in|live at|work at|work for|weigh|cost|is called|is named) (?!an? )|(?:(?:his|her|their|the|its|my) )?(?P<thing>(?:\w+ ){0,2}?(?:phone|number|mobile|email|address|addres|birthday|age|boss|bos|salary|height|weight|size|deadline|price|version)) is )(?P<value>.+)$")
_AGED = re.compile(r"^(?:(?:the )?user |he |she |it |they )?(?:is|turned) (\d+)(?: year old)?$")
_WHOSE = {"his": "he", "he": "he", "her": "she", "she": "she"}


def _single(sentence):
    """What it says something about, the value, and who it belongs to if that is plain."""
    every = words(sentence)
    text, whose = " ".join(every), next((_WHOSE[w] for w in every if w in _WHOSE), "")
    if found := _SINGLE.match(text):
        return found["verb"] or found["thing"], f" {found['value']} ", whose
    if found := _AGED.match(text):
        return "age", f" {found[1]} ", whose


def _clash(a, b):
    return a[0] == b[0] and (a[2] == b[2] or not a[2] or not b[2]) and a[1] not in b[1] and b[1] not in a[1]


def clashes(facts):
    """Sentences in one note that can't both be true, the older one first."""
    # shortcut: only the last 200 sentences, because every pair is compared.
    every = [(line, one) for line in sentences(facts)[-200:] if (one := _single(line))]
    return [(old, new) for i, (old, a) in enumerate(every) for new, b in every[i + 1:] if _clash(a, b)]


def corrects(heard):
    """Whether the user corrects something. "I also work at Tesco" doesn't."""
    return bool(re.search(r"\b(?:now|actually|moved|no longer|any ?more|changed?|instead|correct(?:ion)?|wrong|new|not)\b", heard, re.I)) and not re.search(r"\b(?:also|other|another|second|too|both|as well)\b", heard, re.I)


def without(facts, new):
    """The facts without what the new ones correct."""
    lines, new = [], [one for line in sentences(new) if (one := _single(line))]
    for line in facts.split("\n"):
        old = sentences(line)
        kept = [s for s in old if not ((one := _single(s)) and any(_clash(one, other) for other in new))]
        if len(kept) == len(old):
            lines.append(line)
        elif kept:
            lines.append(" ".join(kept))
    return "\n".join(lines)


def plain(name):
    """"the dog" is "my dog". Empty if a name has more than plain words, because "C" isn't "C++"."""
    if not all(c.isalnum() or c in " '’-_." for c in name):
        return ""
    return " ".join(w for w in words(name) if w not in ("a", "an", "the", "my", "our"))


def twins(note, notes):
    """Notes that seem to be about the same thing."""
    names = {plain(name) for name in [note.name, *note.also]} - {""}
    return [n for n in notes if n.key != note.key and n.is_private == note.is_private and names & {plain(name) for name in [n.name, *n.also]}]


# Health, money, papers and the like, which should not be sent around. Better one too many: the user can change it.
_SENSITIVE = re.compile(r"\b(?:diagnos\w+|medications?|prescri\w+|antidepressants?|therap(?:y|ist)|psychiatr\w+|depress(?:ion|ed)|anxiety|bipolar|adhd|autis\w+|cancer|tumou?r|hiv|aids|std|diabet\w+|epilep\w+|pregnan\w+|miscarriage|abortion|surgery|disabilit\w+|rehab|addict\w+|alcoholi\w+|suicid\w+|salary|earns?|income|net worth|in debt|debts?|loans?|mortgage|bankrupt\w*|iban|sort code|account number|credit score|tax id|passport number|social security|ssn|national insurance|driving licen[cs]e number|divorc\w+|affair|custody|arrested|convict\w+|criminal record|sexual\w*|gay|lesbian|bisexual|transgender|undocumented|asylum)\b|\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,}", re.I)
_WANTED = re.compile(r"\b(?:privately|private note|confidential(?:ly)?|between (?:us|you and me)|to yourself|(?:don['’]?t|do not|never) tell (?:anyone|anybody|others)|(?:keep|this|that|it)(?:['’]s| is| this| that| it)? (?:private|secret))\b", re.I)


def is_sensitive(text):
    return privacy.hide(text) != text or bool(_SENSITIVE.search(text))


def wants_private(heard):
    """Whether the user asked for it."""
    return bool(_WANTED.search(heard))


def check(cases):
    for text in cases["private"]:
        assert is_sensitive(text), text
    for text in cases["open"]:
        assert not is_sensitive(text), text
    for pair in cases["clashes"]:
        assert len(clashes("\n".join(pair))) == 1, pair
    for pair in cases["agrees"]:
        assert not clashes("\n".join(pair)), pair

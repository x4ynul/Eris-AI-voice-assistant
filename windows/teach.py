"""What the user says about skills. Simple ones are understood here, without the AI; for the rest the AI writes a draft in the fixed form.
Whoever wrote it, nothing is saved before the user has seen the steps and allowed them. The same as in Sources/Teach.swift."""
import re, time
import activity, forge, memory, privacy, quick, skill, takeback, timeline, wakeword, workspaces
from skill import Schedule, Skill, Step

_MEANT = {"yes please", "yes do it", "yes go ahead", "go ahead", "do it", "no thanks", "no thank you", "leave it", "not now", "deny", "allow", "allow it", "sure", "okay", "yeah", "nope", "of course", "thanks",
          "thank you", "hello"}
_QUOTED = r"""["“]?(.+?)["”]?"""


# Phrases

def problem(phrase):
    """Why a phrase can't start a skill, or None. It must never take the place of a command such as "stop"."""
    said, whole = wakeword.words(re.sub(r"\{\{[^}]*\}\}", " ", phrase)), wakeword.words(phrase)
    if len(said) < 4:
        return f"“{phrase}” is too short to start a skill."
    if said != whole and " " not in said:
        return f"“{phrase}” needs at least two words of its own, or it would catch too much."
    return f"“{phrase}” already means something else." if is_taken(whole) or whole in _MEANT else None


def is_taken(words):
    """Whether it means something without any skill."""
    import branch, liking, pronunciation, reading, resume  # they need this one
    return bool(wakeword.halt(words) or wakeword.wants_silence(words) is not None or privacy.wants_session(words) is not None or quick.commands_in(words) or takeback.is_meant(words) or resume.is_meant(words) or branch.topic(words) or timeline.wish(words) or workspaces.wish(words) or reading.wish(words) or pronunciation.wish(words) or liking.wish(words) or wakeword.is_all(words))


def clash(one, replacing=None):
    """Another skill that listens to the same words."""
    mine = set(map(wakeword.words, one.phrases))
    other = next((kept for kept in forge.everything() if kept.id not in (one.id, replacing) and mine & set(map(wakeword.words, kept.skill.phrases))), None)
    return other and f"The skill “{other.skill.name}” already starts with these words."


def _values(said, phrase):
    names = skill.placeholders(phrase)
    if not names:
        return {} if said == wakeword.words(phrase) else None
    pattern = " (.+) ".join(re.escape(wakeword.words(part)) for part in re.split(r"\{\{[^}]*\}\}", phrase)).strip()
    match = re.fullmatch(pattern, said)
    return dict(zip(names, match.groups())) if match and not is_taken(said) else None


# Understanding

def wish(text):
    """("learn", skill) if it is understood completely, ("remember", name) for what was just done, ("design",) and ("plan",) for the AI,
    ("run", id, values), ("show",), ("delete", id), ("turn", id, is_on), ("rehearse", id), or None."""
    everything = forge.everything()
    said = re.sub(r"^((please|hey|ok|okay|now) )+|( please)+$", "", wakeword.remainder(text))
    said = re.sub(r"^(can|could|would|will) you (please )?", "", said)
    for one in everything:  # by its own words, or by its name
        for phrase in one.skill.phrases if one.is_ready else []:
            if (values := _values(said, phrase)) is not None:
                return "run", one.id, values
    named = lambda words: next((one for one in everything if wakeword.words(one.skill.name) == words), None)
    kind = "(?:skill|routine|workflow|automation)"
    for pattern, answer in ((rf"(?:run|start|do|activate|use|begin|execute) (?:the |my )?(.+?)(?: {kind})?", lambda id: ("run", id, {})), (rf"(?:the |my )?(.+?) {kind}", lambda id: ("run", id, {})),
                            (rf"(?:delete|remove|forget) (?:the |my )?(.+?)(?: {kind})?", lambda id: ("delete", id)), (rf"(?:try|test|rehearse) (?:the |my )?(.+?)(?: {kind})?", lambda id: ("rehearse", id))):
        if (match := re.fullmatch(pattern, said)) and (one := named(match[1])):
            return answer(one.id)
    if (match := re.fullmatch(rf"(?:turn|switch) (on|off) (?:the |my )?(.+?) {kind}", said)) and (one := named(match[2])):
        return "turn", one.id, match[1] == "on"
    if re.fullmatch(r"(?:show|list|open|what are)(?: me)? (?:all )?(?:the |my |your )?skills|(?:what|which) skills (?:do you (?:have|know)|have i (?:made|taught you))", said):
        return "show",
    raw = plain(text)
    called = rf"(?:,? (?:as|and call it|and name it|called|named)[,:]? {_QUOTED})?"
    if match := (re.fullmatch(rf"(?:please )?(?:remember|save|learn|keep) (?:how (?:you|to) (?:just )?(?:did|do) (?:that|this|it)|(?:that|this|it) as a (?:new )?(?:skill|routine)){called}", raw, re.I)
                 or re.fullmatch(rf"(?:please )?(?:turn|make) (?:that|this|it) (?:in ?to )?a (?:new )?(?:skill|routine){called}", raw, re.I)):
        return "remember", match[1] or ""
    if one := _taught(raw) or _planned(raw, everything):
        return ("design",) if one.problem or clash(one) else ("learn", one)
    if re.match(r"(?:split|break) (?:it|this|that|the (?:work|task|job)) (?:up |down )?(?:in|into) (?:[\w-]+ ){0,3}(?:parts|steps|pieces|tasks|chunks)\b|do (?:it|this|that) in (?:several |smaller |separate )?(?:parts|pieces)\b|(?:this is )?a (?:big|large|huge) (?:task|project|job)[:,.]", raw, re.I):
        return "plan",
    is_change = any(re.fullmatch(rf"(?:change|edit|update|adjust|improve|rename) (?:.* )?{re.escape(wakeword.words(one.skill.name))}(?: (?:skill|routine|workflow|automation|so|to|and|that|by|with|from)\b.*)?", said) for one in everything)
    return ("design",) if is_change or _is_design(raw) else None


def plain(text):
    """Without the name at the start, and without the full stop."""
    text = text.strip()
    if (first := re.match(r"(?:(?:hey|ok|okay) )?([\w.]+)[,.!]? +", text, re.I)) and wakeword.is_all(first[1]):
        text = text[first.end():]
    return re.sub(r"^(?:please|can you|could you),? ", "", text, flags=re.I).strip(" .!?")


def _is_design(raw):
    has = lambda pattern: re.search(pattern, raw, re.I)
    if has(r"^(?:what|how|why|who|which|is|are|does|did)\b"):
        return False
    if has(r"\b(?:what|how|why|who|which|where) (?:should|do|does|did|can|could|would|will|is|are) (?:i|we|you|they|he|she|it)\b"):
        return False  # "When I say hello to my mum, what should I bring?"
    return bool(has(r"^(?:i want you to |i'd like you to |let's )?(?:learn|teach yourself|create|make|build|set up|add|write|design|change|edit|update|adjust|rename|fix) (?:me )?(?:(?:a|an|the|my|this|that|another) )?"
                    r"(?:[\w'-]+ ){0,4}(?:skill|automation)(?:$|[,:.]| (?:that|which|to(?! (?:my|the|your|his|her|our|their)\b)|for|called|named|so|from|and|with|where|when|whenever|every)\b)")
                or has(r"^(?:when|whenever|every time|each time|always when) i say\b")
                or has(r"^(?:when|whenever|every time|each time)\b.*\b(?:file|download|screenshot|picture|document|pdf|opens?|quits?|closes?|launch(?:es)?|starts?|lands?|arrives?)\b.*(?:,| then | do | move | open | tell )") and not ("," in raw and "should" not in raw and _is_statement(raw.split(",", 1)[1].strip()))
                or (when := has(r"^(?:every|each) (?:day|morning|evening|night|weekday|weekend|hour|\d+ (?:minutes|hours)|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"
                                r"(?: (?:at|by) (?:[\d:.]+(?: ?[ap]\.?m\b\.?| ?o.?clock)?|noon|midnight))?(?: in the \w+| at night)?,? *")) and not _is_statement(raw[when.end():]))


def _is_statement(text):
    """"The bus is late": something is told, and nothing is to be done."""
    return bool(not re.match(r"(?:i want|i'd like|i need) ", text, re.I)
                and re.match(r"(?:the|a|an|my|our|your|his|her|their|there|i|i'm|we|he|she|they|it|it's|you|people|some|this|that|these|those)\b", text, re.I))


def _taught(raw):
    """"When I say movie time, dim the screen and turn on silent mode.\""""
    start = re.match(r"(?:(?:learn|teach yourself|create|make|add) (?:this|a|a new|the)? ?(?:skill|routine)?[:,]? ?)?(?:when|whenever|every time|each time) i say[,:]? ", raw, re.I)
    if not start:
        return None
    rest, found = raw[start.end():], None
    if match := re.fullmatch(r"""["“'‘](.+?)[,.]?["”'’][,:;]? *(.+)""", rest) or re.fullmatch(r"([^,:;]+)[,:;] *(.+)", rest):
        found = match[1], steps(match[2])
    else:  # speech comes without commas: the first place after which everything is a command
        words = rest.split()
        found = next(((" ".join(words[:i]), some) for i in range(1, min(len(words), 7)) if (some := steps(" ".join(words[i:])))), None)
    if not found or not found[1]:
        return None
    phrase = memory.clean(found[0])
    return Skill(skill.capital(phrase), found[1], phrases=[phrase])


def steps(text):
    """None if any part of it isn't known: a skill that leaves something out is worse than one that takes the AI a moment."""
    text = re.sub(r"^(?:i want you to|you should|you|please|then|just|to) ", "", text, flags=re.I).strip(" .!,")
    found = []

    def add(part):
        part = part.strip(" .!,")
        if (wait := re.fullmatch(r"wait (?:for )?(.+)", part, re.I)) and (seconds := quick.seconds_in(wakeword.words(wait[1]))) and seconds <= 3600:
            found.append(Step("wait", str(seconds)))
        elif say := re.fullmatch(r"""say ["“']?(.+?)["”']?""", part, re.I):
            found.append(Step("say", say[1]))
        elif part and forge.knows(part):
            found.append(Step("do", part))
        else:
            return False
        return True
    for part in re.sub(r",? and then |,? then |, and ", ", ", text, flags=re.I).split(", "):
        if part and not add(part) and not (" and " in part and all([add(one) for one in part.split(" and ")])):  # "open Notes and dim the screen"
            return None
    return found or None


def _planned(raw, everything):
    """"Every weekday at 8, tell me the weather." What isn't an everyday command becomes a request to the AI at that time."""
    if re.match(r"(?:what|how|why|who|which|when|is|are|do|does|did|i|we|he|she|they|it|my)\b", raw, re.I) or not (found := schedule(raw)):
        return None
    when, *around = found
    before, after = around
    # "Add a meeting every Monday at 10 to my calendar" and "Write a poem about waking up every day at 6" are things to do now.
    if _is_statement(after.strip(" ,")) if not before else (not re.match(r"remind me\b", before, re.I) and (
            _is_statement(before) or re.search(r"\w", after) or re.search(r":|\b(?:i|we|he|she|they|it|people)\b|^(?:write|translate|explain|describe|compose|draft|add|create|make|book|plan)\b", before, re.I))):
        return None
    what = " ".join(filter(None, (part.strip(" ,.:") for part in around)))
    what = re.sub(r"^(?:i want you to|you should|please|then) ", "", what, flags=re.I)
    if len(what.split()) < 2 and not steps(what):
        return None
    if named := re.fullmatch(r"(?:run|start|do|use) (?:the |my )?(.+?)(?: skill| routine)?", what, re.I):
        if one := next((one for one in everything if wakeword.words(one.skill.name) == wakeword.words(named[1])), None):
            return None if one.skill.event else skill.replace(one.skill, schedule=when)
    reminder = re.fullmatch(r"remind me (?:to |about |that )?(.+)", what, re.I)
    some = [Step("say", f"Reminder: {reminder[1]}.")] if reminder else steps(what) or [Step("ai", skill.capital(what) + ".")]
    new = Skill(skill.capital(memory.clean(" ".join(what.split()[:6]))), some, schedule=when)
    return None if any(one.id == new.id and one.skill.steps != some for one in everything) else new  # the AI finds another name


_DAY = "(?:mon|tues|wednes|thurs|fri|satur|sun)days?"
_AT = r"(?:at |by )?(?:(\d{1,2})(?:[:. ](\d{2}))?(?: ?([ap])\.? ?m\b\.?| ?o.?clock)?|(noon|midnight))(?: in the (morning|afternoon|evening)| at (night))?"
_WHEN = re.compile(rf"\b(?:every|each) (?:(\d{{1,3}} )?(minutes?|hours?)|(day|morning|afternoon|evening|night|weekday|weekend|{_DAY}(?:(?:, and |, | and ){_DAY})*),? {_AT})(?![\w:])", re.I)


def schedule(raw):
    """The times in a sentence, and what is left before and after them."""
    match = _WHEN.search(raw)
    if not match:
        return None
    count, unit, days, hour, minute, half, word, part, night = (one and one.lower() for one in match.groups())
    if unit:
        when = Schedule(every=int(count or 1) * (60 if unit.startswith("hour") else 1))
        if not 5 <= when.every <= 10080:
            return None
    else:
        hour, minute = int(hour) if hour else 12 if word == "noon" else 0, int(minute or 0)
        if half and not 1 <= hour <= 12:
            return None
        if half == "p" and hour < 12 or not half and not word and (part or night or days) in ("afternoon", "evening", "night") and 1 <= hour < 12:
            hour += 12
        elif half == "a" and hour == 12:
            hour = 0
        if hour > 23 or minute > 59:
            return None
        when = Schedule(f"{hour:02}:{minute:02}", {"weekday": [1, 2, 3, 4, 5], "weekend": [6, 7]}.get(days) or [i for i, name in enumerate(("mon", "tue", "wed", "thu", "fri", "sat", "sun"), 1) if name in days])
    return when, raw[:match.start()], raw[match.end():]


# With the AI

_STARTS = {
    "plan": """The user wants this done in parts, by the app. Don't do the work now. Split it into 2 to 8 parts and write them as a skill whose steps are “ai”, each a complete request of its own that names everything \
it needs. Give each an “id”; “needs” lists the parts it waits for ([] if none), so that others can run at the same time; “priority” 0 to 9 for the most important first. Later parts take earlier answers as \
{{id}}. The last one checks the results against the request and tells the user the outcome in two sentences. Write it as <skill once>{…}</skill>.""",
    "remember": """The user wants what you just did as a skill, to do the same again later. This is what was done: DID. Keep only what mattered, in a form that also works next time. “•••” hides something secret: \
leave that step out and say so.""",
    "design": """The user talks about skills: things you do again in the same way, on a phrase, at a time or when something happens. If it is clear what it should do, write it now; if not, ask one short question."""}
_FORM = """
A skill is JSON in <skill>…</skill>, which the app takes out of your reply, checks, and shows to the user for approval. Say only one short sentence with it, never read it out, and never claim that it is saved.
{"name": "Movie time", "description": "…", "phrases": ["movie time"], "steps": [{"do": "turn on silent mode"}, …]}
Optional: "inputs": [{"name": "city", "question": "Which city?", "value": "a default"}], used as {{city}}, also in phrases; "schedule": {"time": "08:00", "days": [1,2,3,4,5]} (1 is Monday), {"time": …, "date": "2027-03-01"} \
or {"every": 30} minutes; "event": {"file": "~/Downloads", "ending": "pdf"}, {"opens": "Zoom"} or {"quits": "Zoom"}.
Each step does exactly one thing: "do": only one of the everyday commands the app knows by itself (volume, mute, play, pause, next song, brighter, dim the screen, open or quit an app that is installed, open one of the user's saved workspaces, set a timer, turn on or off silent mode); "say": text; \
"wait": seconds; "move" or "copy": a path, with "to": a folder; "run": one plain PowerShell command, such as Start-Process 'https://…'; "ai": a request to you at that time, only if it takes judgement, because it costs tokens; \
"ask": a question that waits for the user's OK; "use": another skill's name, with "with": {"city": "…"}.
A step may also have "if" and "check" (whether it worked): one of {"exists": path}, {"runs": app}, {"between": ["18:00", "23:00"]}, {"days": [6, 7]}, {"contains": [text, words]}, each with "not": true if wanted; "each": "~/Downloads/*.png" or \
"{{files}}", then {{item}}; "retries": 0 to 3; "timeout": seconds; "otherwise": "stop", "go on" or "undo"; "undo": [simple steps], though moved files go back by themselves; "id" and "needs". {{last}} is the answer of the step before, {{file}} and {{files}} what landed, {{today}} the date. For what landed: {"each": "{{files}}", "move": "{{item}}", "to": "~/Documents/PDF"}.
Write paths with /. Prefer do, move and say over run, and run over ai. Lists stand in [ ], also with one thing in them. Leave out what isn't needed. No other words exist, and scripts of its own aren't possible."""


def instructions(kind, now=None, did=()):
    """Sent along only with a request about skills, so that the others don't pay for it."""
    return (_STARTS[kind].replace("DID", " | ".join(did) or "see the conversation") + _FORM
            + (f"\nThis is the skill as it is now. Write all of it again with the change, and keep its name unless asked:\n{now.body}" if now else ""))


def draft(reply):
    """What a reply holds: the JSON, and whether it is meant for once."""
    match = memory.SKILL.search(reply)
    return match and (re.sub(r"^\s*```(?:json)?|```\s*$", "", match[2]), bool(match[1]))


def lately(now=None):
    """The last thing that was done, from the list of activity: only what worked, and not what was only read."""
    now = now or time.time()
    counts = [act for act in activity.acts if not act.is_held and not act.heard.startswith("Skill: ") and act.heard not in ("Settings", "Something private") and now - act.time < 3600]
    return (counts[-1].heard, [f"{act.what}: {act.detail[:400]}" for act in counts if act.heard == counts[-1].heard][-20:]) if counts else None


def unpack(data):
    """The most a skill from someone else can be: its own format, or the instructions of an Agent Skill (SKILL.md), as one request to the AI.
    Scripts that come with those are left out."""
    text = data[:200_001].decode("utf-8-sig", "replace").replace("\r\n", "\n").strip()
    if not text.startswith("---"):
        return skill.read(text)
    parts = re.fullmatch(r"---\s*\n(.*?)\n---\s*\n(.+)", text, re.S)
    if not parts:
        raise skill.Problem("That isn't a skill.")
    line = lambda key: next((one[len(key) + 1:].strip(" \"'\r") for one in parts[1].split("\n") if one.startswith(key + ":")), "")
    what = parts[2].strip()
    if len(what) > 3900:
        raise skill.Problem("Its instructions are too long for me: 3900 characters at most.")
    return skill.read({"name": skill.capital(line("name").replace("-", " "))[:60], "description": line("description")[:400], "steps": [{"ai": f"Follow these instructions:\n{what}"}]})

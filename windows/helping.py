"""The tour: things to try, each ticks itself off when it was done. And "something isn't working": looks at one part after the other, repairs nothing, and offers the one
step that helps. The same as in Sources/Helping.swift."""
import json, re, sys, threading
import connections, health, microphones, privacy, settings, voices, wakeword
import provider as ai

TOUR = {
    "talk": ("Talk to me", "What time is it?", None),
    "timer": ("Set a timer", "Set a timer for one minute", "Said or typed. For this I need no AI."),
    "note": ("Let me remember something", "Remember that my bins go out on Tuesday", "It shows up under Memory, where you can change or delete it."),
    "ask": ("Ask anything", "Explain a solar eclipse in two sentences", "Your AI answers this one."),
    "look": ("Show me a window", "What does this window say?", "Open another app first."),
    "day": ("Look back", "What did I do today?", "From what I kept on this PC. Nothing is sent."),
    "stop": ("Stop me", "Stop everything", "Ends all I'm doing, in every app also with Ctrl+Alt+Esc."),
}
on_change = lambda: None  # the tour, or the check-up
is_checking = is_looking = False  # whether the check-up is open, and whether it is at work
facts, lines = {}, []


def hint(step):
    if step == "talk":
        return (f"Say “{settings.name()[:18]}” first, or hold Ctrl until the orb listens." if settings.get("wakeWord") else
                "Hold Ctrl until the orb listens, and let go when you have said it.")
    return TOUR[step][2]


def did(step):
    if settings.get("onboarded") and not privacy.is_on and step not in settings.get("tourDone"):
        settings.put("tourDone", sorted([*settings.get("tourDone"), step]))
        on_change()


def saw(act):
    """Some steps end as a line of the activity."""
    if act and not act.is_private and not act.is_held:
        if step := {"Remembered something": "note", "Looked at a window": "look", "Read a window": "look"}.get(act.what):
            did(step)


def _quoted(name):
    return f"“{' '.join(name.split())[:40]}”"


def judge(facts):
    """[(the part, whether it is fine, what to say, the step that helps or "")]"""
    get, who = facts.get, facts.get("ai", "claude")
    trouble, command, offline, needs, voice = get("trouble"), get("command"), get("offline", False), get("needs", True), get("voice", "")
    broken = get("broken", [])
    if not get("microphone", True):
        first = "Microphone", False, "I can't find one. Connect one, or type to me.", ""
    else:
        first = "Microphone", True, (f"{_quoted(get('gone'))} isn't connected, so I use another one." if get("gone") else
                                     "There is one. To see whether it hears you, press Test in the settings, under Listening."), ""
    allowed = ("Permission", False, "Windows doesn't let me use the microphone.", "permission") if get("permission") else ("Permission", True, "I may listen.", "")
    problems = {"missing": "It isn't installed, so I only show my answers.", "failed": "It stopped working, so I show my answers. Installing me again should fix it.",
                "no_speech": "My speech recognition isn't installed, so I can't hear you."}
    spoken = (("Voice", False, problems[voice], "install") if voice in problems else
              ("Voice", True, "Silent mode is on, so I show answers instead of speaking." if voice == "silent" else "It is installed.", ""))
    if offline and needs and trouble in (None, "unreachable"):
        mind = "AI", False, f"{ai.title(who)} waits for the internet.", ""
    elif trouble:
        mind = "AI", False, health.title(trouble, who) + "." if command else health.words(trouble, who), "" if command is None else "ai" if command else "settings"
    else:
        mind = "AI", True, f"{ai.title(who)} is ready.", ""
    net = (("Internet", True, "This PC is connected.", "") if not offline else ("Internet", False, "This PC is offline.", "network") if needs else
           ("Internet", True, "This PC is offline. Your AI doesn't need it.", ""))
    more = f", and {len(broken) - 1} more" if len(broken) > 1 else ""
    linked = (("Connections", False, f"The last time, {_quoted(broken[0])} didn't work{more}. Look under Connections in the settings.", "settings") if broken else
              ("Connections", True, "I know of no problem with them." if get("connections") else "Nothing is connected.", ""))
    return [first, allowed, spoken, mind, net, linked]


def step(lines):
    """The first trouble that a step can end."""
    return next((fix for _, is_fine, _, fix in lines if fix and not is_fine), "")


def _may_listen():
    """What Windows notes under Privacy and security, Microphone."""
    if sys.platform != "win32":
        return True
    import winreg
    place = r"Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone"
    for part in ("", r"\NonPackaged"):
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, place + part) as key:
                if winreg.QueryValueEx(key, "Value")[0] == "Deny":
                    return False
        except OSError:
            pass
    return True


def _names():
    import sounddevice as sd
    import audio
    try:
        audio.refresh()
        return microphones.everything()
    except (sd.PortAudioError, ValueError):
        return []


def start(post, voice_failed, is_offline):
    global is_checking, is_looking, lines
    is_checking = True
    if is_looking:
        return on_change()
    is_looking, lines = True, []
    on_change()
    provider, among, name = settings.get("provider"), _names(), settings.get("microphone")
    found = {"microphone": bool(among), "gone": name if name and microphones.pick(name, among) is None else "", "ai": provider, "offline": is_offline, "needs": ai.needs_internet(provider)}

    def work():
        try:
            missing = ai.missing(provider)
        except Exception:  # then the request itself will tell
            missing = None
        found["trouble"], found["command"] = missing or (None, None)
        found["permission"] = "" if _may_listen() else "microphone"
        found["voice"] = ("missing" if not (settings.folder / "voice" / "voices-v1.0.bin").exists() else "no_speech" if not (settings.folder / "speech" / "model.bin").exists() else
                          "failed" if voice_failed else "silent" if settings.get("silentMode") else "")
        used = [one for one in connections.all() if one.is_on]
        found["connections"], found["broken"] = len(used), [one.name for one in used if connections.health(one.id)]
        post(done)

    def done():
        global facts, lines, is_looking
        if not found["trouble"] and (known := health.problem(provider)):
            found["trouble"] = known.trouble  # such as a used-up plan
        facts, lines, is_looking = found, judge(found), False
        on_change()
    threading.Thread(target=work, daemon=True).start()


def close():
    global is_checking
    is_checking = False
    on_change()


def wish(text, name=None, learned=None):
    """"Show me around" is the tour, "something isn't working" the check-up. Only as a whole sentence: "the printer isn't working" is for the AI."""
    said = re.sub(r"^(please|can you|could you) | please$", "", wakeword.remainder(text, name, learned))
    if re.fullmatch(r"show me around|(give me|show me|start|take|continue|open) (a|the) (short |quick )?tour|what can i try", said):
        return "tour"
    if re.fullmatch(r"something( isn t| is not| not) (working|right)( with you)?|something( is| s)? wrong with you|(you re|you are) not working|you (don t|do not) work|check yourself"
                    r"|why (can t|don t) you hear me|what( s| is)? wrong with you", said):
        return "checkup"
    return None


def reply(part):
    return ("Seven things to try are on the left of my window. I tick them off as you do them." if part == "tour" else
            "I'm looking at one part after the other. What I find is on the left of my window.")


def check_shared(file):
    """With made-up facts. Nothing is asked, opened or repaired."""
    import look, quick, reading, timeline
    start = json.loads(file.read_text("utf-8"))["start"]
    for text, wanted in start["wishes"].items():
        assert (wish(text, "Eris", []) or "") == wanted, text
    said = {step: sentence for step, (_, sentence, _) in TOUR.items()}
    assert list(said.values()) == start["tour"]
    # Each sentence does what the tour promises.
    first = {step: (quick.commands_in(sentence, "Eris", [], {}) or [("",)])[0] for step, sentence in said.items()}
    assert first["talk"][0] == "time" and first["timer"][:2] == ("timer", 60) and first["ask"] == first["note"] == ("",), first
    assert look.is_asked(said["look"], "Eris", []) and not reading.wish(said["look"]) and timeline.wish(said["day"]) and wakeword.halt(said["stop"]) == ("everything", "")
    for facts, wrong, fix, part in start["checkup"]:
        lines = judge(facts)
        assert len(lines) == 6 and [line[0] for line in lines if not line[1]] == wrong and step(lines) == fix, (facts, lines)
        assert any(part in line[2] for line in lines), (facts, lines)

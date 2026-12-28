"""Why an AI can't answer. Each program says it in its own words, which are sorted here once."""
import re, threading, time
from dataclasses import dataclass, field
from datetime import date, datetime
import log, provider as ai, usage

SIGNS = [  # the first that fits
    ("signed_out", r"not logged in|\b401\b|unauthorized|invalid api key|authentication_error|run /login"),
    ("limit", r"(hit|reached) your .{0,40}(limit|budget)|usage limit|rate limit|rate_limit|\b429\b|quota|credit balance|out of credits"),
    ("busy", r"\b529\b|overloaded|\b50[0234]\b"),
    ("no_model", r"model .{0,80}(not found|not exist|not supported|not available)|issue with the selected model|model_not_found"),
    ("unreachable", r"connection|connect error|enotfound|econnrefused|timed out|error sending request|network"),
]
CODES = {"unauthorized": "signed_out", "usageLimitExceeded": "limit", "rateLimitExceeded": "limit", "sessionBudgetExceeded": "limit", "serverOverloaded": "busy",
         "policyCapacityUnavailable": "busy", "internalServerError": "busy", "modelNotFound": "no_model"}
FIXES = {"missing": "Install…", "signed_out": "Sign in…", "no_model": "Get the model…", "unreachable": "Start Ollama…"}  # the button in the settings
KINDS = ["no_address", "missing", "outdated", "signed_out", "limit", "busy", "unreachable", "no_model", "stopped", "silent", "unsafe"]  # unsafe: it tried to act without asking


def sort(reason, code=None):
    """None if the words fit nothing known."""
    return CODES.get(code) or next((kind for kind, signs in SIGNS if re.search(signs, reason.lower())), None)


def words(trouble, provider, until=None):
    """Said aloud, so no codes."""
    name = ai.title(provider)
    if provider == "custom" and trouble in ("signed_out", "unreachable", "missing"):
        return {"signed_out": f"{name} didn't accept the key. Enter it again in my settings.",
                "unreachable": f"I couldn't reach {name}. Check that it's running, and its address in my settings.",
                "missing": f"I need Codex to use {name}, and it isn't installed yet. Open my settings and choose Install."}[trouble]
    return {
        "no_address": "I don't know the address of your own AI service yet. Enter it in my settings.",
        "missing": f"{name} isn't installed yet. Open my settings and choose Install.",
        "outdated": f"{'Claude Code' if provider in ai.ACTS_ITSELF else 'Codex'} is too old to ask me before it acts, so I stopped. Update it: run "
                    f"{'claude' if provider in ai.ACTS_ITSELF else 'codex'} update in PowerShell.",
        "signed_out": f"I need you to sign in to {name} first. Open my settings and choose Sign in.",
        "limit": f"You've reached your {name} limit." + (f" It starts afresh {_time(until)}." if until else ""),
        "busy": f"{name} is overloaded right now. Try again in a minute.",
        "unreachable": "I couldn't reach Ollama. Check that it's running." if ai.stays_here(provider) else f"I couldn't reach {name}. Check the internet connection.",
        "no_model": f"{name} doesn't have the model I'm set to use. Choose another one in my settings.",
        "stopped": f"{name} stopped before it answered.",
        "silent": f"{name} stopped responding, so I've given up on that.",
        "unsafe": f"{name} tried to act without asking me, so I stopped it.",
    }[trouble]


def title(trouble, provider):
    """For the window: short, next to the button that solves it."""
    name = ai.title(provider)
    if provider == "custom" and trouble in ("signed_out", "unreachable"):
        return f"{name} refused the key" if trouble == "signed_out" else f"{name} can't be reached"
    if trouble == "missing" and provider in ("chatgpt", "custom"):
        return "Codex isn't installed"
    return {"no_address": "No address yet", "missing": f"{name} isn't installed", "outdated": f"{name} needs an update", "signed_out": f"{name} is signed out", "limit": f"{name} limit reached",
            "busy": f"{name} is overloaded", "unreachable": "Ollama isn't running" if ai.stays_here(provider) else f"{name} can't be reached",
            "no_model": f"{name} model missing", "unsafe": f"{name} was stopped"}.get(trouble, f"{name} doesn't answer")


def _time(moment):
    then = datetime.fromtimestamp(moment)
    return f"at {then:%H:%M}" if then.date() == date.today() else f"on {then:%A %H:%M}"


def failure(provider, reason="", code=None, trouble=None):
    """The end of a request that failed, with the cause if it is a known one. Errors are read aloud, so no codes or JSON."""
    if trouble := trouble or sort(reason, code):
        return [("trouble", trouble), ("done", words(trouble, provider, limit_ends(provider) if trouble == "limit" else None))]
    is_unclear = "{" in reason or "API Error" in reason or len(reason) > 200
    return [("done", f"{ai.title(provider)} had a problem and couldn't answer. Try again in a moment." if is_unclear else reason)]


# Which AIs can't answer at the moment, as far as is known.

@dataclass
class Problem:
    trouble: str
    until: float | None = None
    command: str | None = None
    seen: float = field(default_factory=time.time)

    def is_recent(self, now=None):
        """After ten minutes it is worth another try, also because a limit can be raised."""
        return self.command is not None or (now or time.time()) < min(self.until or float("inf"), self.seen + 600)


problems = {}
on_change = lambda: None
ready = set()  # at the last check
_asking = set()


def problem(provider, now=None):
    found = problems.get(provider)
    return found if found and found.is_recent(now) else None


def _set(provider, found):
    before = problems.get(provider)
    if found:
        problems[provider] = found
    else:
        problems.pop(provider, None)
    if (before and (before.trouble, before.command)) != (found and (found.trouble, found.command)):
        on_change()


def worked(provider):
    _set(provider, None)


def failed(provider, trouble, post):
    _set(provider, Problem(trouble, limit_ends(provider) if trouble == "limit" else None))
    if trouble in FIXES:
        check(provider, post)  # it may have a button


def limit_ends(provider):
    """When a used-up plan starts afresh."""
    return max((use.resets for use in usage.now.plan if use.share >= 0.99 and use.resets > time.time()), default=None) if provider in ai.REPORTS_PLAN else None


def recheck(post):
    """A program may have been started since, such as Ollama after the login."""
    for provider in [p for p, known in problems.items() if known.command is not None]:
        check(provider, post)


def check(provider, post):
    """Asks the program itself, without a request to the AI."""
    if provider in _asking:
        return
    _asking.add(provider)

    def work():
        try:
            missing = ai.missing(provider)
        except Exception as problem:  # then the request itself will tell
            log.add("an AI could not be checked", problem)
            return _asking.discard(provider)
        post(lambda: found(missing))

    def found(missing):
        _asking.discard(provider)
        ready.discard(provider) if missing else ready.add(provider)
        if missing:
            _set(provider, Problem(missing[0], command=missing[1]))
        elif (known := problems.get(provider)) and known.command:
            _set(provider, None)
    threading.Thread(target=work, daemon=True).start()


def notice(provider):
    """What the window shows about the AI in use, before a request runs into it: words, and the command that solves it if there is one."""
    if found := problem(provider):
        return title(found.trouble, provider), found.command
    near = [use for use in usage.now.recent_plan() if use.share >= 0.9 and use.resets > time.time()] if provider in ai.REPORTS_PLAN else []
    if not near:
        return None
    use = max(near, key=lambda use: use.share)
    return f"{ai.title(provider)}: {use.share:.0%} of “{use.name}” used", None


def check_words():
    for reason, trouble in [("Not logged in · Please run /login", "signed_out"), ("API Error: 401 {}", "signed_out"), ("You've hit your limit · resets 3pm", "limit"),
                            ("You've hit your team's shared budget.", "limit"), ('API Error: 529 {"type":"error"}', "busy"), ("Connection error.", "unreachable"),
                            ("The model `x` does not exist", "no_model"), ("exceeded retry limit, last status: 429 Too Many Requests", "limit")]:
        assert sort(reason) == trouble, reason
    assert sort("boom") is None and sort("I read 401k plans") is None and sort("x", "usageLimitExceeded") == "limit"
    for provider in ai.PROVIDERS:
        for kind in KINDS:
            assert len(words(kind, provider)) > 20 and title(kind, provider)
    now = time.time()
    assert Problem("limit", now + 60, seen=now).is_recent(now) and not Problem("limit", now + 60, seen=now).is_recent(now + 61)
    assert Problem("signed_out", command="x", seen=now - 9999).is_recent(now) and not Problem("busy", seen=now - 601).is_recent(now)

"""How much thinking a request needs, judged by its words, so that this costs nothing. The same as in Sources/Routing.swift."""
import re
import settings, wakeword

EASY, NORMAL, HARD = range(3)
CLAUDE = ["haiku", "sonnet", "opus"]  # on "Auto". These names always mean the newest of their kind

_HARD = re.compile(r"\b(?:(?:write|build|make|create|develop|design|program|debug|fix|refactor) (?:\w+ ){0,4}(?:app|script|website|web page|program|code|function|game|bug|essay|report|presentation|business plan)"
                   r"|analy[sz]e|research|in depth|in detail|step by step|prove|business plan|strategy|pros and cons|compare)\b")
# What is remembered has to be exact, and a small model likes to add to it.
_NOT_EASY = re.compile(r"\b(?:remember|forget|note|why|explain|difference|plan|email|mail|calendar|summar\w+|translate|write|rewrite|draft|should|best|recommend|find|look up|latest|news)\b")
_EASY = re.compile(r"\b(?:open|close|quit|play|pause|skip|mute|unmute|volume|brightness|scroll|click|press|type|switch|go back|hide|minimi[sz]e|thanks|thank you|hello|hi|hey|good morning|good night"
                   r"|(?:what|who|where|when|how (?:much|many|old|tall|far|long|big)) (?:is|was|are|were|s|did|does|do)|what \w+)\b")


def effort(request):
    text = _bare(request)
    count = len(text.split())
    if count > 80 or _HARD.search(text):
        return HARD
    return EASY if count <= 14 and not _NOT_EASY.search(text) and _EASY.search(text) else NORMAL


# Work that some AIs do better than others. The user can give each kind to one of them.
ROLES = {"coder": "Coding", "researcher": "Research", "writer": "Writing"}
_ROLES = {
    "coder": r"(?:write|build|make|create|develop|program|code|fix|debug|refactor|test|review) (?:\w+ ){0,4}(?:app|website|web page|script|code|function|program|bug|unit tests?|game)|debug|refactor",
    "researcher": r"research|look into|latest (?:studies|research)|compare (?:\w+ ){0,5}(?:prices|models|products|options|reviews)",
    "writer": r"(?:write|draft|rewrite|edit|proofread|shorten|polish) (?:\w+ ){0,4}(?:email|letter|essay|article|blog|post|speech|cv|story|poem|text|paragraph|message|toast)",
}
ADVICE = {
    "coder": "This is work for a careful programmer: read what is there first, make the smallest change that fully works, run it to check, and say what you could not check",
    "researcher": "This is work for a careful researcher: use several independent and recent sources, check them against each other, name them, and say what stays uncertain",
    "writer": "This is work for a good editor: plain words, the user's own voice, no filler. Show the text itself, but don't add talk around it",
}


def _bare(request):
    return re.sub(rf"^(?:(?:hey|ok|okay) )?{re.escape(wakeword.words(settings.name()))}\b ?", "", wakeword.words(request))


def role(request):
    text = re.sub(r" (?:called|named) .*", "", _bare(request))  # a folder called Code
    return next((name for name, signs in _ROLES.items() if re.search(rf"\b(?:{signs})\b", text)), None)


def asked(request):
    """The one the user wants to hear about this, by name: "ask ChatGPT what it thinks"."""
    found = re.match(r"(?:(?:please|and|now|so|can you|could you) )*(?:ask|check with|(?:what|how) (?:does|would)) (claude|chat ?gpt|(?:the|my) (?:local (?:model|ai|server)|own ai))\b", _bare(request))
    if not found:
        return None
    name = found[1]
    return "claude" if name == "claude" else "chatgpt" if name.startswith("chat") else "custom" if name.endswith(("server", "own ai")) else "local"


def check():
    for easy in ("Turn the volume up a bit", "Eris, open Notepad", "What's the capital of Australia?", "Thanks"):
        assert effort(easy) == EASY, easy
    for normal in ("Remember that my sister is vegetarian", "Why is the sky blue?", "What's in my calendar today?", "Move the files from Downloads into a folder by month"):
        assert effort(normal) == NORMAL, normal
    for hard in ("Build me a website for my bakery", "Research the best e-bikes and compare them", "Write a script that renames my photos"):
        assert effort(hard) == HARD, hard
    for request, wanted in {"Build me a website for my bakery": "coder", "Eris, fix the bug in my script": "coder", "Research the best e-bikes": "researcher", "Compare the prices of these phones": "researcher",
                            "Draft an email to my landlord": "writer", "Shorten this paragraph": "writer", "Open the app": None, "What's the weather?": None, "Read my email": None,
                            "Make a folder called Code": None, "Play the game trailer": None, "Send a message to Ana": None}.items():
        assert role(request) == wanted, request
    for request, wanted in {"Ask ChatGPT what it thinks of that": "chatgpt", "what would Claude say?": "claude", "Eris, ask the local model for a joke": "local", "Ask Tom about ChatGPT": None,
                            "What is ChatGPT?": None, "Open Claude": None, "Does Claude cost money?": None}.items():
        assert asked(request) == wanted, request

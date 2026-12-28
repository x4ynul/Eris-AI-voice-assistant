"""“Look at this”: one picture of the window in front, taken only when the user asks for it. It is never written to a file."""
import os, re, sys
import privacy, wakeword

_THING = r"(?:page|window|screen|tab|error|error message|message|email|article|document|spreadsheet|pdf|picture|photo|image|chart|graph|table|form|website|site|code|dialog|text|paragraph|slide)"
_PLACE = r"(?:(?:my|the|this) (?:screen|window|page|tab)|(?:the )?page i m on)"
_END = r"(?: (?:please|for me|to me|now|right now|here|quickly|out|again|and (?!that).+))*$"
_ASKS = re.compile(r"^(?:(?:hey|ok|okay|so|please|now|and|can you|could you|would you|will you|just) )*(?:" + "|".join([
    rf"(?:(?:have|take) a )?look at (?:this|that|(?:this|that) (?:{_THING}|one|thing)|{_PLACE})(?:{_END}| (?:what|how|why|is|can|tell) .+$)",
    rf"(?:tell me )?what(?: is| does it say| do you see| can you see)?(?: this| that)? on (?:my|the) screen{_END}",
    rf"what(?: am i looking at| in this window| do you see| can you see){_END}", rf"(?:describe|tell me) what you see{_END}",
    rf"(?:can|do) you see (?:this|my screen|the screen|this {_THING}){_END}",
    r"(?:read|explain|summari[sz]e|translate|describe|check|fix|proofread|reply to|answer|help me with) (?:me )?"
    rf"(?:this {_THING}|{_PLACE})(?: (?:in|into|to) (?:simple |plain )?\w+)?{_END}",
    rf"what(?: is| s)?(?: wrong with)? this {_THING}(?: about| mean| say)?{_END}", rf"what does this (?:{_THING} (?:say|mean)|button do){_END}",
    rf"(?:why am i getting|how (?:do|can) i fix) this error{_END}", rf"is this (?:email|message|page|website|site) (?:a scam|spam|real|safe|legit|genuine){_END}",
    rf"what do you think (?:of|about) this {_THING}{_END}"]) + ")")
_PRIVATE = ["password", "bitwarden", "lastpass", "dashlane", "keepass", "proton pass", "nordpass", "enpass", "passbolt", "authenticator", "authy", "2fas", "roboform", "buttercup"]


def is_asked(text, name=None, learned=None):
    """Only for whole sentences that clearly mean the screen, because the picture leaves this computer.
    "What does that mean?" is about the last answer, and "translate this text: …" brings its own text."""
    said = wakeword.remainder(text, name, learned)
    if re.search(r":\s+\S|\n\s*\S", text) or len(said.split()) > 20 or re.search(
            r"\b(don t|dont|do not|not|never|stop|remind|remember|why did|did|you made|you just|we|he|she|they|yesterday|earlier)\b", said):
        return False
    return bool(_ASKS.match(said))


def is_private(*texts):
    """Goes by names, so a password on an ordinary page is not noticed."""
    return any(word in " ".join(texts).lower() for word in _PRIVATE) or "1password" in " ".join(texts).lower()


def choose(windows, own):
    """The first window that isn't the assistant's own, a toolbar or a strip."""
    return next(((w, title) for w, process, title, width, height in windows if process != own and width > 150 and height > 80 and width < height * 6), None)


def take(own_windows, done):
    """Calls done(picture as JPEG or None, app or what went wrong) on the main thread."""
    if sys.platform != "win32":
        return done(None, "I can only look at windows on Windows.")
    import win
    from PySide6.QtCore import QBuffer, QIODevice, Qt, QTimer
    from PySide6.QtGui import QImage
    front = choose(win.windows(), os.getpid())
    if not front:
        return done(None, "I can't see an open window to look at.")
    window, title = front
    app = win.program_of(window) or "an app"
    if is_private(app, title):
        return done(None, f"I don't look at {app}, because it holds passwords.")
    if name := privacy.excluded(app):
        return done(None, f"I don't look at {name}, because it's on your list of excluded apps.")
    for own in own_windows:
        win.hide_from_pictures(own, True)

    def shoot():
        try:
            is_front = (choose(win.windows(), os.getpid()) or [None])[0] == window  # another one may have come up meanwhile
            taken = win.picture(*win.bounds_of(window)) if is_front else None
        finally:
            for own in own_windows:
                win.hide_from_pictures(own, False)
        if not taken:
            return done(None, "I couldn't look at that window.")
        pixels, width, height = taken
        image = QImage(pixels, width, height, width * 4, QImage.Format.Format_RGB32)
        if max(width, height) > 1568:  # Claude shrinks anything larger, so more would only be slower
            image = image.scaled(1568, 1568, Qt.AspectRatioMode.KeepAspectRatio, Qt.TransformationMode.SmoothTransformation)
        buffer = QBuffer()
        buffer.open(QIODevice.OpenModeFlag.WriteOnly)
        image.save(buffer, "JPEG", 85)
        done(bytes(buffer.data()), app)
    QTimer.singleShot(150, shoot)  # the screen has to be drawn once more without them


def check():
    asked = lambda text: is_asked(text, "Eris", [])
    for yes in ["Eris, look at this", "Look at this error and tell me how to fix it", "What's on my screen?", "What am I looking at", "Can you see this?", "Summarise this page", "What does this error mean?",
                "Translate this email please", "What's wrong with this code", "Look at this, what is it?", "Is this email a scam?", "Summarise the page I'm on", "Translate this text into French"]:
        assert asked(yes), yes
    for no in ["Explain this", "Look at that restaurant in Leeds we talked about", "What is this song", "Look at the file on my desktop", "Read this", "Open the page", "Summarise the news", "Turn off my screen",
               "What does that mean?", "Don't look at my screen", "Translate this text into French: good morning", "Is there a crack on my screen?", "Describe this picture you made", "Can you see this working?"]:
        assert not asked(no), no
    assert is_private("1Password") and is_private("chrome", "Saved passwords") and not is_private("chrome", "News")
    assert choose([(1, 9, "own", 900, 700), (2, 5, "strip", 1400, 40), (3, 5, "page", 1400, 880), (4, 6, "x", 800, 600)], 9) == (3, "page") and choose([], 9) is None

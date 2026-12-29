"""The text that is selected in the window in front, as Windows hands it out (UI Automation), and the clipboard. Nothing is ever copied for it.
The same as in Sources/Selected.swift."""
import ctypes, os, sys, time
from ctypes import byref, c_int, c_uint, c_void_p, wintypes
from reading import MOST, Refusal

EDIT, DOCUMENT, TEXT = 50004, 50030, 50020  # kinds of elements


class Change:
    """One selection. It can be replaced only if the field says where it is and what stands there: else nobody could tell whether it worked.
    field is None where Windows only lets us read."""
    def __init__(self, text, app, field=None):
        self.app, self.field, self.done = app, field, None
        self.place = field and field.range()
        held = field and field.selected()
        self.can_replace = bool(held and held.strip() and same(held, text) and field.is_writable())
        self.old = held if self.can_replace else text

    def _put(self, text, start):
        """A program may need a moment, or do nothing at all."""
        self.field.put(text)
        place = start, start + self.field.length(text)
        for i in range(6):
            if same(self.field.text(place), text):
                return place
            time.sleep(0.08 if i < 5 else 0)

    def replace(self, new):
        """None if it worked, or why not. Not on the main thread: a program that hangs must not hold Eris up."""
        if not self.can_replace or self.done:
            return "I can't change the text there."
        if self.field.range() != self.place or not same(self.field.selected(), self.old):
            return "You have selected something else since, so I left the text as it is."
        if place := self._put(new, self.place[0]):
            self.done = place, new
            return None
        if same(self.field.text(self.place), self.old):
            return f"{self.app} didn't take the new text, so nothing has changed."
        return f"{self.app} didn't take the new text the way I wrote it. Look at it, and undo it there if it isn't right."

    def take_back(self):
        import activity
        if not self.done or not same(self.field.text(self.done[0]), self.done[1]) or not self.field.is_writable():
            return activity.Undo.CHANGED
        self.field.select(self.done[0])
        if not same(self.field.selected(), self.done[1]) or not self._put(self.old, self.done[0][0]):
            return "Couldn't undo it"
        self.done = None


def same(one, other):
    """Every kind of field has its own sign for a new line."""
    plain = lambda text: None if text is None else text.replace("\r\n", "\n").replace("\r", "\n")
    return plain(one) == plain(other)


class Box:
    """A text field of Windows itself, which most small programs use. Browsers and Word have their own."""
    def __init__(self, window):
        import win
        self.window = window
        name = ctypes.create_unicode_buffer(64)
        win.user32.GetClassNameW(wintypes.HWND(window), name, 64)
        self.is_field, self.is_rich = "edit" in name.value.lower(), "rich" in name.value.lower()

    def _style(self):
        import win
        return win.user32.GetWindowLongW(wintypes.HWND(self.window), -16)

    def _send(self, message, w=0, l=0):
        import win
        result = ctypes.c_size_t()
        done = win.user32.SendMessageTimeoutW(wintypes.HWND(self.window), c_uint(message), w, l, c_uint(2), c_uint(1000), byref(result))  # SMTO_ABORTIFHUNG
        return result.value if done else None

    def _all(self):
        if self.is_secret():
            return None
        size = (self._send(0x0E) or 0) + 1  # WM_GETTEXTLENGTH
        if size > 4_000_000:
            return None
        words = ctypes.create_unicode_buffer(size)
        if self._send(0x0D, ctypes.c_size_t(size), words) is None:  # WM_GETTEXT
            return None
        return (words.value.replace("\r\n", "\r") if self.is_rich else words.value).encode("utf-16-le", "surrogatepass")  # a rich one counts a new line as one

    def is_secret(self):
        return bool(self._style() & 0x20)  # ES_PASSWORD

    def is_writable(self):
        import win
        return self.is_field and not self._style() & 0x820 and bool(win.user32.IsWindowEnabled(wintypes.HWND(self.window)))  # ES_READONLY

    def range(self):
        start, end = wintypes.DWORD(), wintypes.DWORD()
        return (start.value, end.value) if self._send(0xB0, byref(start), byref(end)) is not None else None  # EM_GETSEL

    def select(self, place):
        self._send(0xB1, ctypes.c_size_t(place[0]), ctypes.c_ssize_t(place[1]))  # EM_SETSEL

    def text(self, place):
        held = self._all()
        return held and held[place[0] * 2:place[1] * 2].decode("utf-16-le", "replace")

    def selected(self):
        place = self.range()
        return place and self.text(place)

    def _native(self, text):
        return text.replace("\r\n", "\n").replace("\r", "\n").replace("\n", "\r" if self.is_rich else "\r\n")

    def length(self, text):
        return len(self._native(text).encode("utf-16-le", "surrogatepass")) // 2

    def put(self, text):
        self._send(0xC2, ctypes.c_size_t(1), ctypes.c_wchar_p(self._native(text)))  # EM_REPLACESEL, which the program's own undo knows, too


# UI Automation, by the places of its methods. Only on a thread of its own, and nothing of it outlives the "with".

class Automation:
    def __enter__(self):
        import win
        self._win, self._things = win, []
        win.ole32.CoInitializeEx(None, 0)
        try:
            maker = c_void_p()
            win.ole32.CoCreateInstance.argtypes = [c_void_p, c_void_p, wintypes.DWORD, c_void_p, c_void_p]
            win.ole32.CoCreateInstance.restype = ctypes.HRESULT
            win.ole32.CoCreateInstance(byref(win._id("{FF48DBA4-60EF-4201-AA87-54103EEF594E}")), None, 1, byref(win._id("{30CBE57D-D9D0-452A-AB13-7AC5AC4825EE}")), byref(maker))
            self._things.append(maker)
        except OSError:
            self.__exit__()
            raise
        self._maker = maker
        return self

    def __exit__(self, *_):
        for thing in reversed(self._things):
            table = ctypes.cast(thing, ctypes.POINTER(ctypes.POINTER(c_void_p)))[0]
            ctypes.WINFUNCTYPE(ctypes.c_ulong, c_void_p)(table[2])(thing)  # Release
        self._win.ole32.CoUninitialize()

    def _get(self, thing, place, *arguments):
        """What the method hands out: another object, or None."""
        found = c_void_p()
        self._win._call(thing, place, *arguments, byref(found))
        if found.value:
            self._things.append(found)
            return found

    def _number(self, thing, place):
        value = c_int()
        self._win._call(thing, place, byref(value))
        return value.value

    def _words(self, thing, place, *arguments):
        words = c_void_p()
        self._win._call(thing, place, *arguments, byref(words))
        if not words.value:
            return ""
        try:
            return ctypes.wstring_at(words.value)
        finally:
            ctypes.windll.oleaut32.SysFreeString(words)

    def focused(self):
        return self._get(self._maker, 8)

    def element(self, window):
        return self._get(self._maker, 6, wintypes.HWND(window))

    def process(self, element):
        return self._number(element, 20)

    def kind(self, element):
        return self._number(element, 21)

    def name(self, element):
        return self._words(element, 23)

    def class_name(self, element):
        return self._words(element, 30)

    def is_secret(self, element):
        return bool(self._number(element, 35))

    def window(self, element):
        window = c_void_p()
        self._win._call(element, 36, byref(window))
        return window.value

    def box(self, element):
        r = wintypes.RECT()
        self._win._call(element, 43, byref(r))
        return r.left, r.top, r.right, r.bottom

    def _pattern(self, element):
        try:
            return self._get(element, 14, c_int(10014), byref(self._win._id("{32EBA289-3583-42C9-9C59-3B6D9A1E9B6A}")))  # IUIAutomationTextPattern
        except OSError:  # it has no text of that kind
            return None

    def _ranges(self, element, place):
        pattern = self._pattern(element)
        found = pattern and self._get(pattern, place)
        return [one for i in range(min(self._number(found, 3), 200)) if (one := self._get(found, 4, c_int(i)))] if found else []

    def selected(self, element):
        return "\n".join(self._words(one, 12, c_int(MOST + 1)) for one in self._ranges(element, 5))

    def visible(self, element):
        """The part of a long text that can be seen."""
        return "\n".join(self._words(one, 12, c_int(MOST)) for one in self._ranges(element, 6))

    def box_of_line(self, element, line):
        """Where these words stand in it, or None."""
        words = ctypes.windll.oleaut32.SysAllocString
        words.restype, words.argtypes = c_void_p, [ctypes.c_wchar_p]
        line = c_void_p(words(line))
        try:
            for one in self._ranges(element, 6):
                if found := self._get(one, 8, line, c_int(0), c_int(0)):
                    return self._box_of_range(found)
        finally:
            ctypes.windll.oleaut32.SysFreeString(line)

    def _box_of_range(self, one):
        boxes, data, last = c_void_p(), c_void_p(), ctypes.c_long(-1)
        self._win._call(one, 10, byref(boxes))
        if not boxes.value:
            return None
        ole = ctypes.windll.oleaut32
        try:
            ole.SafeArrayGetUBound(boxes, 1, byref(last))
            if last.value < 3 or ole.SafeArrayAccessData(boxes, byref(data)):
                return None
            left, top, width, height = ctypes.cast(data, ctypes.POINTER(ctypes.c_double))[0:4]
            ole.SafeArrayUnaccessData(boxes)
            return tuple(map(round, (left, top, left + width, top + height)))
        finally:
            ole.SafeArrayDestroy(boxes)

    def walk(self, root, is_closed=lambda kind: False, most=1500, seconds=2):
        """(element, its kind, how deep) of everything the user can see in it, in its order. shortcut: a huge window is not read to its end."""
        walker, waiting, end = self._get(self._maker, 14), [(root, 0)], time.monotonic() + seconds
        while waiting and most and time.monotonic() < end:
            element, depth = waiting.pop()
            most -= 1
            try:
                kind = self.kind(element)
                if depth and (following := self._get(walker, 6, element)):
                    waiting.append((following, depth))
                if is_closed(kind) or self._number(element, 38):  # IsOffscreen
                    continue
                if self.is_secret(element):
                    continue
                yield element, kind, depth
                if inside := self._get(walker, 4, element):
                    waiting.append((inside, depth + 1))
            except OSError:  # it is gone already
                continue


def read(window, app):
    """(its text, Change). Raises Refusal or OSError."""
    import look, win
    nothing = Refusal(f"I can't see any selected text in {app}.")
    with Automation() as screen:
        element = screen.focused()
        process = element and screen.process(element)
        if not element or process == os.getpid():  # the user typed to Eris, so its own window has the focus
            element, root = None, screen.element(window)
            for one, kind, _ in screen.walk(root) if root else ():
                if kind in (EDIT, DOCUMENT) and screen.selected(one).strip():
                    element = one
                    break
            if not element:
                raise nothing
        elif process != win.process_of(window):
            look.allow(win.program(process) or app, "")
        if screen.is_secret(element):
            raise Refusal("That is a password field. I don't read those.")
        text, at = screen.selected(element), screen.window(element)
    field = Box(at) if at else None
    if field and (not field.is_field or field.is_secret()):
        field = None
    change = Change(text or field and field.selected() or "", app, field)
    if not change.old.strip():
        raise nothing
    if len(change.old) > MOST:
        raise Refusal("That is too much text for me at once. Select a smaller part of it.")
    return change.old, change


# The clipboard: looked at only when the user asks for it, in that request

SECRET = "What's on your clipboard is marked as secret, like a password, so I don't read it."


def is_marked():
    """Whether the program that copied it asks others to leave it alone, as password managers do."""
    import win
    user32, kernel32 = win.user32, win.kernel32
    number = lambda name: user32.RegisterClipboardFormatW(ctypes.c_wchar_p(name))
    if any(user32.IsClipboardFormatAvailable(number(name)) for name in ("ExcludeClipboardContentFromMonitorProcessing", "Clipboard Viewer Ignore")):
        return True
    if not user32.IsClipboardFormatAvailable(history := number("CanIncludeInClipboardHistory")):
        return False
    if not user32.OpenClipboard(None):
        return True  # nobody can say
    try:
        user32.GetClipboardData.restype, kernel32.GlobalLock.restype = c_void_p, c_void_p
        held = user32.GetClipboardData(history)
        value = held and kernel32.GlobalLock(c_void_p(held))
        if not value:
            return True
        may = ctypes.cast(value, ctypes.POINTER(wintypes.DWORD))[0]
        kernel32.GlobalUnlock(c_void_p(held))
        return not may
    finally:
        user32.CloseClipboard()


def owner():
    """The program that copied it, if it still says so."""
    import win
    win.user32.GetClipboardOwner.restype = wintypes.HWND
    window = win.user32.GetClipboardOwner()
    return win.program_of(window) if window else ""


def clipboard(is_secret, app, text, files=(), has_picture=False):
    """Its text. Raises Refusal with what to say instead. text is a function, so what is secret isn't even fetched."""
    import look, workspaces
    if is_secret:
        raise Refusal(SECRET)
    if app:
        look.allow(app, "")
    if files:
        raise Refusal(f"There {'is a file' if len(files) == 1 else f'are {len(files)} files'} on your clipboard: {workspaces.listed(list(files))}.")
    held = text()
    if held and held.strip():
        if len(held) > MOST:
            raise Refusal(f"There is a very long text on your clipboard, with {len(held)} characters. That is too much for me at once.")
        return held
    raise Refusal("There is a picture on your clipboard, and no text." if has_picture else "There is no text on your clipboard.")


def read_clipboard():
    """On the main thread."""
    from PySide6.QtGui import QGuiApplication
    is_here = sys.platform == "win32"
    is_secret, app = is_here and is_marked(), is_here and owner()
    held = QGuiApplication.clipboard().mimeData()
    if held is None:
        raise Refusal("I couldn't open your clipboard. Try again.")
    files = [] if is_secret else [url.fileName() for url in held.urls() if url.isLocalFile()]
    return clipboard(is_secret, app, held.text, files, held.hasImage())


def write_clipboard(text):
    from PySide6.QtGui import QGuiApplication
    QGuiApplication.clipboard().setText(text)


def check():
    import activity

    class Fake:
        """A text field that lives here."""
        def __init__(self, words, place):
            self.words, self.place, self.can_write, self.is_deaf = words, place, True, False

        range = lambda self: self.place
        text = lambda self, place: self.words[slice(*place)]
        selected = lambda self: self.text(self.place)
        length = lambda self, text: len(text)
        is_writable = lambda self: self.can_write

        def select(self, place):
            self.place = place

        def put(self, new):
            if not self.is_deaf:
                self.words = self.words[:self.place[0]] + new + self.words[self.place[1]:]
                self.place = (self.place[0] + len(new),) * 2
    one = Fake("Dear Anna, helo there. Bye", (11, 15))
    change = Change("helo", "Notepad", one)
    assert change.can_replace and change.replace("Hello,") is None and one.words == "Dear Anna, Hello, there. Bye"
    assert change.replace("x") and change.take_back() is None and one.words == "Dear Anna, helo there. Bye" and change.take_back() == activity.Undo.CHANGED
    two = Fake("one two", (0, 3))
    other = Change("one", "Notepad", two)
    two.place = 4, 7
    assert "something else" in other.replace("1") and two.words == "one two"
    two.place = 0, 3
    assert other.replace("1") is None and two.words == "1 two"
    two.words = "X two"
    assert other.take_back() == activity.Undo.CHANGED and two.words == "X two"
    deaf = Fake("one", (0, 3))
    deaf.is_deaf = True
    assert Change("one", "Notepad", deaf).replace("1") == "Notepad didn't take the new text, so nothing has changed."
    deaf.can_write = False
    assert not Change("one", "Notepad", deaf).can_replace and not Change("other", "Notepad", Fake("one", (0, 3))).can_replace and not Change("web", "chrome").can_replace
    assert Change("a\nb", "", Fake("a\r\nb", (0, 4))).old == "a\r\nb"

    # As a line of the activity: it can be taken back, and is never written down.
    before, activity.is_checking = activity.acts, True
    try:
        three = Fake("one", (0, 3))
        change = Change("one", "Notepad", three)
        assert change.replace("two") is None
        activity.add("shorten it", "Changed the selected text", "the text in Notepad", level=2, group="g", taking_back=activity.Undo({}, is_secret=True, selection=change))
        assert "one" not in activity.way_back(activity.acts[-1]).dump() and activity.take_back(activity.acts[-1]) is None and three.words == "one"
    finally:
        activity.acts, activity.is_checking = before, False
        activity.tidy()

    def said(*arguments):
        try:
            return "read: " + clipboard(*arguments)
        except Refusal as refusal:
            return refusal.words

    def fetched():
        raise AssertionError("what is secret must not be fetched")
    assert said(False, "notepad", lambda: "Hello") == "read: Hello" and said(True, "", fetched) == SECRET and "passwords" in said(False, "Bitwarden", fetched)
    assert said(False, "", lambda: " \n") == "There is no text on your clipboard." and "a.txt" in said(False, "", fetched, ["a.txt"]) and "picture" in said(False, "", lambda: "", (), True)
    if sys.platform == "win32":
        _check_real()


def _check_real():
    """With a small window of its own, so nobody's text is read. Its field belongs to this process, which has to answer while it is asked."""
    import threading
    import win
    make = win.user32.CreateWindowExW
    make.restype = wintypes.HWND
    find = lambda kind, style, words: make(0, kind, words, c_uint(style), 0, 0, 200, 80, None, None, None, None)
    for kind in ("EDIT", "RICHEDIT50W"):
        if kind != "EDIT":
            ctypes.WinDLL("msftedit")
        window = find(kind, 0x80000000 | 0x4, "")  # WS_POPUP, ES_MULTILINE; never shown
        field = Box(window)
        try:
            win.user32.SetWindowTextW(wintypes.HWND(window), ctypes.c_wchar_p("Dear Anna,\r\nhelo there. Bye"))
            start = 11 if field.is_rich else 12
            field.select((start, start + 4))
            change = Change("helo", "Check", field)
            assert change.can_replace and change.replace("Hello,\nyou") is None, (kind, field.range(), field.selected())
            assert same(field.text((0, 99)), "Dear Anna,\nHello,\nyou there. Bye"), field.text((0, 99))
            assert change.take_back() is None and same(field.text((0, 99)), "Dear Anna,\nhelo there. Bye"), field.text((0, 99))
        finally:
            win.user32.DestroyWindow(wintypes.HWND(window))
    secret = find("EDIT", 0x80000000 | 0x20, "hunter2")
    assert Box(secret).is_secret() and Box(secret).text((0, 9)) is None and not Box(secret).is_writable()
    win.user32.DestroyWindow(wintypes.HWND(secret))
    problems = []

    def ask():
        try:
            with Automation() as screen:
                root = screen.element(win.user32.GetDesktopWindow())  # only the desktop itself, not what is on it
                assert root and isinstance(screen.name(root), str) and len(screen.box(root)) == 4 and not screen.is_secret(root) and screen.kind(root)
        except Exception as problem:
            problems.append(problem)
    thread = threading.Thread(target=ask)
    thread.start()
    thread.join(20)
    assert not thread.is_alive() and not problems, problems

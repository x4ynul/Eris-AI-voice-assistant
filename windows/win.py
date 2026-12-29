"""The few things only Windows itself can do: windows in front, keys, sound and pictures of the screen. Loads on Windows only."""
import ctypes, ntpath
from ctypes import POINTER, byref, c_float, c_int, c_uint, c_void_p, wintypes

user32, gdi32 = ctypes.WinDLL("user32"), ctypes.WinDLL("gdi32")
kernel32, dwmapi, ole32 = ctypes.WinDLL("kernel32"), ctypes.WinDLL("dwmapi"), ctypes.WinDLL("ole32")
for library, result, names in [(user32, wintypes.HWND, "GetForegroundWindow GetWindow GetTopWindow"), (user32, wintypes.HDC, "GetDC"),
                               (gdi32, c_void_p, "CreateCompatibleDC CreateCompatibleBitmap SelectObject"), (kernel32, wintypes.HANDLE, "OpenProcess")]:
    for name in names.split():
        getattr(library, name).restype = result
gdi32.BitBlt.argtypes = [c_void_p, c_int, c_int, c_int, c_int, c_void_p, c_int, c_int, wintypes.DWORD]
gdi32.GetDIBits.argtypes = [c_void_p, c_void_p, c_uint, c_uint, c_void_p, c_void_p, c_uint]


# Windows

def front_window():
    return user32.GetForegroundWindow()


def process_of(window):
    process = wintypes.DWORD()
    user32.GetWindowThreadProcessId(wintypes.HWND(window), byref(process))
    return process.value


def program_of(window):
    return program(process_of(window))


def program(process):
    """Such as "chrome"."""
    handle = kernel32.OpenProcess(0x1000, False, process)  # PROCESS_QUERY_LIMITED_INFORMATION
    if not handle:
        return ""
    path, size = ctypes.create_unicode_buffer(1024), wintypes.DWORD(1024)
    kernel32.QueryFullProcessImageNameW(wintypes.HANDLE(handle), 0, path, byref(size))
    kernel32.CloseHandle(wintypes.HANDLE(handle))
    return ntpath.splitext(ntpath.basename(path.value))[0]


def title_of(window):
    words = ctypes.create_unicode_buffer(300)
    user32.GetWindowTextW(wintypes.HWND(window), words, 300)
    return words.value


def bounds_of(window):
    """What is visible of it, in real pixels: left, top, right, bottom."""
    r = wintypes.RECT()
    if dwmapi.DwmGetWindowAttribute(wintypes.HWND(window), 9, byref(r), ctypes.sizeof(r)):  # DWMWA_EXTENDED_FRAME_BOUNDS
        user32.GetWindowRect(wintypes.HWND(window), byref(r))
    left, top = user32.GetSystemMetrics(76), user32.GetSystemMetrics(77)  # of all screens together
    return (max(r.left, left), max(r.top, top), min(r.right, left + user32.GetSystemMetrics(78)), min(r.bottom, top + user32.GetSystemMetrics(79)))


def windows(with_minimised=False):
    """Those the user can see, from front to back: (window, process, title, width, height)."""
    found, seen, window = [], set(), user32.GetTopWindow(None)
    while window and window not in seen:  # it could go round when windows change places meanwhile
        seen.add(window)
        hidden = c_int(0)
        dwmapi.DwmGetWindowAttribute(wintypes.HWND(window), 14, byref(hidden), 4)  # DWMWA_CLOAKED: on another desktop, or asleep
        is_tool = user32.GetWindowLongW(wintypes.HWND(window), -20) & 0x80  # WS_EX_TOOLWINDOW
        if user32.IsWindowVisible(wintypes.HWND(window)) and (with_minimised or not is_minimised(window)) and not hidden.value and not is_tool:
            left, top, right, bottom = bounds_of(window)
            name = ctypes.create_unicode_buffer(64)
            user32.GetClassNameW(wintypes.HWND(window), name, 64)
            if name.value not in ("Progman", "WorkerW", "Shell_TrayWnd"):  # the desktop and the taskbar
                found.append((window, process_of(window), title_of(window), right - left, bottom - top))
        window = user32.GetWindow(wintypes.HWND(window), 2)  # GW_HWNDNEXT
    return found


def is_ordinary(window):
    """No dialog, and nothing without a frame, such as the picture while an app starts."""
    return not user32.GetWindow(wintypes.HWND(window), 4) and bool(user32.GetWindowLongW(wintypes.HWND(window), -16) & 0xC40000)  # GW_OWNER; WS_CAPTION or WS_THICKFRAME


def box_of(window):
    """([left, top, width, height] with its unseen border, whether it is maximised)."""
    r = wintypes.RECT()
    user32.GetWindowRect(wintypes.HWND(window), byref(r))
    return [r.left, r.top, r.right - r.left, r.bottom - r.top], bool(user32.IsZoomed(wintypes.HWND(window)))


class _Screen(ctypes.Structure):
    _fields_ = [("size", wintypes.DWORD), ("full", wintypes.RECT), ("area", wintypes.RECT), ("flags", wintypes.DWORD)]


def screens():
    """All of each, and the part without the taskbar, the main one first."""
    found = []

    def add(monitor, *_):
        one = _Screen(size=ctypes.sizeof(_Screen))
        if user32.GetMonitorInfoW(wintypes.HANDLE(monitor), byref(one)):
            found.append((not one.flags & 1, *([r.left, r.top, r.right - r.left, r.bottom - r.top] for r in (one.full, one.area))))  # MONITORINFOF_PRIMARY
        return True
    user32.EnumDisplayMonitors(None, None, ctypes.WINFUNCTYPE(wintypes.BOOL, c_void_p, c_void_p, c_void_p, wintypes.LPARAM)(add), wintypes.LPARAM(0))
    return [(full, area) for _, full, area in sorted(found, key=lambda one: one[0])]


def move(window, box, is_max):
    """Doesn't wait for a program that hangs. One with more rights than Eris refuses, and stays."""
    window, (x, y, w, h) = wintypes.HWND(window), box
    if user32.IsZoomed(window):
        user32.ShowWindowAsync(window, 9)  # SW_RESTORE
    if is_max:  # then only the screen counts, and how large it is when it no longer fills that
        x, y, w, h = x + w // 8, y + h // 8, w * 3 // 4, h * 3 // 4
    for _ in range(2):  # on a screen with another scale it changes its size by itself
        user32.SetWindowPos(window, None, c_int(int(x)), c_int(int(y)), c_int(int(w)), c_int(int(h)), 0x4014)  # ASYNCWINDOWPOS, NOACTIVATE, NOZORDER
    if is_max:
        user32.ShowWindowAsync(window, 3)  # SW_MAXIMIZE


class _Entry(ctypes.Structure):
    _fields_ = [("size", wintypes.DWORD), ("usage", wintypes.DWORD), ("process", wintypes.DWORD), ("heap", c_void_p), ("module", wintypes.DWORD), ("threads", wintypes.DWORD),
                ("parent", wintypes.DWORD), ("priority", ctypes.c_long), ("flags", wintypes.DWORD), ("name", ctypes.c_wchar * 260)]


def programs():
    """All that run right now, such as {"chrome", "spotify"}, also those without a window."""
    kernel32.CreateToolhelp32Snapshot.restype = wintypes.HANDLE
    snapshot, entry, found = kernel32.CreateToolhelp32Snapshot(2, 0), _Entry(size=ctypes.sizeof(_Entry)), set()  # TH32CS_SNAPPROCESS
    more = kernel32.Process32FirstW(wintypes.HANDLE(snapshot), byref(entry))
    while more:
        found.add(ntpath.splitext(entry.name)[0].lower().replace(" ", ""))
        more = kernel32.Process32NextW(wintypes.HANDLE(snapshot), byref(entry))
    kernel32.CloseHandle(wintypes.HANDLE(snapshot))
    return found


def close(window):
    """Asks it to close, so it can still ask about unsaved work."""
    return bool(user32.PostMessageW(wintypes.HWND(window), 0x10, 0, 0))  # WM_CLOSE


def is_minimised(window):
    return bool(user32.IsIconic(wintypes.HWND(window)))


def raise_window(window):
    """Brings it to the front, also when it is minimised. Windows may only let it blink instead."""
    if is_minimised(window):
        user32.ShowWindowAsync(wintypes.HWND(window), 9)  # SW_RESTORE
    user32.SetForegroundWindow(wintypes.HWND(window))


def hide_from_pictures(window, on):
    user32.SetWindowDisplayAffinity(wintypes.HWND(window), 0x11 if on else 0)  # WDA_EXCLUDEFROMCAPTURE, since Windows 10 2004


def picture(left, top, right, bottom):
    """The pixels of a part of the screen, four bytes each: (bytes, width, height)."""
    width, height = right - left, bottom - top
    screen = user32.GetDC(None)
    memory = gdi32.CreateCompatibleDC(c_void_p(screen))
    bitmap = gdi32.CreateCompatibleBitmap(c_void_p(screen), width, height)
    before = gdi32.SelectObject(c_void_p(memory), c_void_p(bitmap))
    done = gdi32.BitBlt(memory, 0, 0, width, height, screen, left, top, 0x00CC0020 | 0x40000000)  # SRCCOPY | CAPTUREBLT
    gdi32.SelectObject(c_void_p(memory), c_void_p(before))
    head = (wintypes.DWORD * 10)(40, width, (-height) & 0xFFFFFFFF, 1 | 32 << 16)  # BITMAPINFOHEADER, top row first
    pixels = ctypes.create_string_buffer(width * height * 4)
    lines = gdi32.GetDIBits(memory, bitmap, 0, height, pixels, head, 0)
    gdi32.DeleteObject(c_void_p(bitmap))
    gdi32.DeleteDC(c_void_p(memory))
    user32.ReleaseDC(None, c_void_p(screen))
    return (pixels.raw, width, height) if done and lines == height else None


# Keys

def press(key, times=1):
    for _ in range(times):
        for flags in (1, 3):  # KEYEVENTF_EXTENDEDKEY, then with KEYEVENTF_KEYUP
            user32.keybd_event(key, 0, flags, 0)


# Sound

def _id(text):
    guid = (ctypes.c_byte * 16)()
    ole32.CLSIDFromString(ctypes.c_wchar_p(text), byref(guid))
    return guid


def _call(thing, place, *arguments):
    """A method of a COM object by its place in the table. Raises OSError if it fails."""
    table = ctypes.cast(thing, POINTER(POINTER(c_void_p)))[0]
    kinds = [type(a) if isinstance(a, ctypes._SimpleCData) else c_void_p for a in arguments]
    return ctypes.WINFUNCTYPE(ctypes.HRESULT, c_void_p, *kinds)(table[place])(thing, *arguments)


class Speakers:
    """The volume and the sound of the device that plays right now. Raises OSError if there is none."""
    def __enter__(self):
        ole32.CoInitializeEx(None, 2)
        self._things = []
        maker = self._new()
        ole32.CoCreateInstance.argtypes = [c_void_p, c_void_p, wintypes.DWORD, c_void_p, c_void_p]
        ole32.CoCreateInstance.restype = ctypes.HRESULT
        ole32.CoCreateInstance(byref(_id("{BCDE0395-E52F-467C-8E3D-C4579291692E}")), None, 1, byref(_id("{A95664D2-9614-4F35-A746-DE8DB63617E6}")), byref(maker))
        self._device = self._new()
        try:
            _call(maker, 4, c_uint(0), c_uint(1), byref(self._device))  # GetDefaultAudioEndpoint(eRender, eMultimedia)
        except OSError:
            self.__exit__()
            raise
        return self

    def __exit__(self, *_):
        for thing in reversed(self._things):
            if thing:
                table = ctypes.cast(thing, POINTER(POINTER(c_void_p)))[0]
                ctypes.WINFUNCTYPE(ctypes.c_ulong, c_void_p)(table[2])(thing)  # Release

    def _new(self):
        self._things.append(c_void_p())
        return self._things[-1]

    def _part(self, name):
        part = self._new()
        _call(self._device, 3, byref(_id(name)), wintypes.DWORD(1), c_void_p(), byref(part))  # Activate
        return part

    @property
    def _volume(self):
        return self._part("{5CDF2C82-841E-4546-9722-0CF74078229A}")  # IAudioEndpointVolume

    def level(self):
        value = c_float()
        _call(self._volume, 9, byref(value))
        return round(value.value * 100)

    def set_level(self, percent):
        _call(self._volume, 7, c_float(percent / 100), c_void_p())

    def mute(self, on):
        _call(self._volume, 14, c_int(on), c_void_p())

    def is_playing(self):
        value = c_float()
        _call(self._part("{C02216F6-8C67-4B5B-9D00-D008E73E0064}"), 3, byref(value))  # IAudioMeterInformation
        return value.value > 0.0001


def check():
    """On a real Windows PC. Changes nothing, and makes no sound."""
    assert isinstance(program_of(front_window()), str) and isinstance(windows(), list) and len(windows(with_minimised=True)) >= 0
    assert any(name.startswith("python") for name in programs()) and untouched() >= 0
    assert screens() and all(area[2] <= full[2] for full, area in screens()) and all(len(box_of(window)[0]) == 4 and is_ordinary(window) in (True, False) for window, *_ in windows())
    pixels, width, height = picture(0, 0, 40, 30)
    assert (len(pixels), width, height) == (4800, 40, 30)
    try:
        with Speakers() as speakers:
            print("volume:", speakers.level(), "playing:", speakers.is_playing())
    except OSError as problem:
        print("no speakers here:", problem)


class _LastInput(ctypes.Structure):
    _fields_ = [("size", c_uint), ("at", c_uint)]


def untouched():
    """Seconds since the last key or movement of the mouse."""
    last = _LastInput(ctypes.sizeof(_LastInput))
    if not ctypes.windll.user32.GetLastInputInfo(byref(last)):
        return 0
    return ((ctypes.windll.kernel32.GetTickCount() - last.at) & 0xFFFFFFFF) / 1000

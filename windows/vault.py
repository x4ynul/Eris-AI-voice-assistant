"""Seals private notes with the key that Windows keeps for the user who is signed in (DPAPI). It protects a copy of the disk or a backup,
and against the AI. Another program that runs as the user could open them as well."""
import base64, ctypes, sys


class _Blob(ctypes.Structure):
    _fields_ = [("size", ctypes.c_uint32), ("data", ctypes.POINTER(ctypes.c_char))]


def _call(name, data, place):
    """`place` is the note's key in the database, so that one sealed note can't be put in place of another."""
    if sys.platform != "win32":
        raise OSError("only Windows can do this")
    crypt, kernel = ctypes.WinDLL("crypt32", use_last_error=True), ctypes.WinDLL("kernel32")
    blob = lambda raw: _Blob(len(raw), ctypes.cast(ctypes.create_string_buffer(raw, len(raw)), ctypes.POINTER(ctypes.c_char)))
    given, extra, out = blob(data), blob(place.encode()), _Blob()
    if not getattr(crypt, name)(ctypes.byref(given), None, ctypes.byref(extra), None, None, 1, ctypes.byref(out)):  # 1: never a dialog
        raise OSError(f"{name} failed: {ctypes.get_last_error()}")
    try:
        return ctypes.string_at(out.data, out.size)
    finally:
        kernel.LocalFree(ctypes.cast(out.data, ctypes.c_void_p))


protect = lambda data, place: _call("CryptProtectData", data, place)
unprotect = lambda data, place: _call("CryptUnprotectData", data, place)


def seal(text, place):
    return base64.b64encode(protect(text.encode(), place)).decode()


def unseal(text, place):
    return unprotect(base64.b64decode(text), place).decode()


def pretend():
    """For checks away from Windows."""
    global protect, unprotect
    protect = lambda data, place: b"x" + bytes(b ^ 90 for b in place.encode() + b"|" + data)

    def unprotect(data, place):
        opened = bytes(b ^ 90 for b in data[1:])
        if not opened.startswith(place.encode() + b"|"):
            raise OSError("sealed for another place")
        return opened[len(place.encode()) + 1:]

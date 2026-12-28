"""Looks for a newer release at every start and once a day. It only says so: the user starts the update. Also starting with Windows."""
import json, re, subprocess, sys, threading, urllib.request
from pathlib import Path
import log, settings

REPOSITORY = "x4ynul/Eris-AI-voice-assistant"


def version():
    try:
        return (Path(__file__).resolve().parents[1] / "VERSION").read_text("utf-8").strip()
    except OSError:
        return "0"


def _is_wanted():
    return settings.get("onboarded") and settings.get("findUpdates")


def look(post, found):
    """Calls found(newer version or None) on the main thread."""
    if not _is_wanted():
        return found(None)

    def work():
        # The name is all it tells about this PC.
        request = urllib.request.Request(f"https://api.github.com/repos/{REPOSITORY}/releases/latest", headers={"User-Agent": "Eris"})
        try:
            with urllib.request.urlopen(request, timeout=30) as reply:
                tag = json.load(reply)["tag_name"]
        except (OSError, ValueError, KeyError, TypeError):
            return  # offline: try again tomorrow
        post(lambda: found(tag.removeprefix("v") if _is_wanted() and is_newer(tag, version()) else None))
    threading.Thread(target=work, daemon=True).start()


def is_newer(tag, than):
    parts = lambda text: ([int(n) for n in re.findall(r"\d+", text)] + [0] * 4)[:4]
    return bool(re.fullmatch(r"v?\d+(\.\d+)*", tag)) and parts(tag) > parts(than)


def install():
    """The same command as the first time. It ends the running copy and starts the new one."""
    subprocess.Popen(["powershell", "-NoExit", "-ExecutionPolicy", "Bypass", "-Command",
                      f"irm https://raw.githubusercontent.com/{REPOSITORY}/main/windows/install.ps1 | iex"],
                     cwd=Path.home(),  # a folder in use can't be renamed
                     creationflags=getattr(subprocess, "CREATE_NEW_CONSOLE", 0))


# Starting with Windows. Windows keeps this, and the user can also change it in Task Manager.

_RUN = r"Software\Microsoft\Windows\CurrentVersion\Run"
_ALLOWED = r"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run"  # an odd first byte: switched off in Task Manager


def starts_at_login():
    if sys.platform != "win32":
        return False
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, _RUN) as key:
            winreg.QueryValueEx(key, "Eris")
    except OSError:
        return False
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, _ALLOWED) as key:
            return not winreg.QueryValueEx(key, "Eris")[0][0] & 1
    except (OSError, IndexError, TypeError):
        return True


def start_at_login(on):
    """Returns whether Windows accepted it."""
    if sys.platform != "win32":
        return False
    import winreg
    try:
        with winreg.CreateKey(winreg.HKEY_CURRENT_USER, _RUN) as key:
            if on:
                python = Path(sys.executable).with_name("pythonw.exe")
                winreg.SetValueEx(key, "Eris", 0, winreg.REG_SZ, f'"{python}" "{Path(__file__).resolve().with_name("eris.py")}" --login')
            elif starts_at_login():
                winreg.DeleteValue(key, "Eris")
        if on:
            with winreg.CreateKey(winreg.HKEY_CURRENT_USER, _ALLOWED) as key:
                try:
                    winreg.DeleteValue(key, "Eris")
                except FileNotFoundError:
                    pass
    except OSError as problem:
        log.add("starting at login could not be changed", problem)
        return False
    return True


def check():
    assert is_newer("v1.2.0", "1.1.9") and is_newer("2", "1.9.9") and is_newer("v1.10", "1.9")
    assert not is_newer("v1.1.0", "1.1.0") and not is_newer("v1.0", "1.1.0") and not is_newer("nightly", "1.0") and not is_newer("v2.0-beta", "1.0")

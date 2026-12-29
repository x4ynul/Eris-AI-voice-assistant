"""Runs a PowerShell command in an AppContainer, the box that Windows enforces for apps from its store. In there it can work in the
assistant's own folders and read Windows and installed programs, but not the user's files. It has no network, not even this PC's own
servers, no clipboard, and no other app's windows.

The app calls wrap(). The command then starts this file as a program of its own, which makes the box and waits for it."""
import base64, contextlib, hashlib, json, os, re, subprocess, sys, threading
from pathlib import Path

NAME = "app.eris.assistant.box"
FAILED = 125
LONGEST = 8000  # of a command, in bytes; Windows allows 32,767 for a whole line, and this one is packed into another
holds = False  # until check() has seen it hold on this PC
# These could ask something outside the box to act.
_DOORS = re.compile(r"://|\b(?:start(?:-process)?|saps|ii|invoke-item|explorer|rundll32|mshta|schtasks|wmic|comobject|com_object|wscript|cscript|shellexecute|add-type|dllimport|gcm|get-command|iex|invoke-expression|cmd|process|\w+-(?:wmi|cim|scheduled)\w*|\w*invoke\w*)\b|&\s*[($]|\^", re.I)


def takes(command):
    return holds and len(command.encode()) <= LONGEST and not _DOORS.search(command)


def wrap(command):
    """The PowerShell command that runs this one in the box."""
    import guard
    quoted = lambda text: "'" + re.sub("(['\u2018-\u201b])", r"\1\1", str(text)) + "'"  # PowerShell ends a text at curly quotes too
    python = Path(sys.executable).with_name("python.exe")  # the app itself runs without a console
    packed = base64.b64encode(command.encode()).decode()
    return (f"[Console]::OutputEncoding = [Text.Encoding]::UTF8; & {quoted(python)} -I {quoted(Path(__file__).resolve())} --box "
            f"{quoted(guard.WORKSPACE)} {quoted(packed)}")


def prepare(*folders):
    """Lets the box, and nothing else, work in these folders. Lasts, so once is enough."""
    who = _Windows().sid_text()
    for folder in folders:
        folder.mkdir(parents=True, exist_ok=True)
        _icacls(folder, "/grant", f"*{who}:(OI)(CI)(M)")


def program(id, words, folder, may_use_network, keys=()):
    """The words that start a program of a connection in a box of its own. keys: the variables that go in with it."""
    given = json.dumps([_name(id), words, str(folder), may_use_network, list(keys)])
    return [str(Path(sys.executable).with_name("python.exe")), "-I", str(Path(__file__).resolve()), "--program", base64.b64encode(given.encode()).decode()]


_name = lambda id: f"{NAME}.{hashlib.sha256(id.encode()).hexdigest()[:32]}"  # Windows takes 64 letters at most


def open_to(id, folders=(), files=()):
    """Lets the box of this connection work in these folders, and read these files or folders. Lasts until close_to()."""
    who = _Windows(_name(id)).sid_text()
    for path, right in [*((folder, "(OI)(CI)(M)") for folder in folders), *((file, "(OI)(CI)(RX)" if os.path.isdir(file) else "(RX)") for file in files)]:
        _icacls(path, "/grant", f"*{who}:{right}")


def close_to(id, paths):
    box = _Windows(_name(id))
    who = box.sid_text()
    for path in paths:
        if os.path.exists(path):
            _icacls(path, "/remove:g", f"*{who}")
    box.userenv.DeleteAppContainerProfile(_name(id))


def _icacls(path, *what):
    subprocess.run([_system("icacls.exe"), str(path), *what, "/Q"], check=True, timeout=60, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=subprocess.CREATE_NO_WINDOW)


def _system(name):
    return os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32", name)


def start():
    """Tries the box in the background. Until it has held, and wherever it doesn't, its commands wait for the user as before."""
    if sys.platform == "win32":
        threading.Thread(target=_try, daemon=True).start()


def _try():
    global holds
    import guard, log, settings
    try:
        prepare(guard.WORKSPACE, guard.REPORTS)
        problem = trial(guard.WORKSPACE, settings.folder)
    except (OSError, subprocess.SubprocessError) as error:
        return log.add("the box did not start", error)
    holds = not problem
    if problem:
        log.add("the box does not hold", part=problem)


def trial(workspace, outside):
    """What a command in the box must not be able to do, tried on this PC. 0 if it holds, or the number of the part that failed."""
    import socket, uuid
    name = f".box-{uuid.uuid4().hex}"
    inside, secret, new = workspace / name, outside / name, outside / (name + "-new")
    door = socket.create_server(("127.0.0.1", 0))
    quoted = lambda path: "'" + str(path).replace("'", "''") + "'"
    # The number after "exit" tells which part failed. The first address never answers, so only a refusal comes at once. To this PC's
    # own servers Windows doesn't refuse, it stays silent.
    command = f"""
try {{ Set-Content -LiteralPath {quoted(inside)} 'x' -ErrorAction Stop }} catch {{ exit 1 }}
try {{ Set-Content -LiteralPath {quoted(new)} 'x' -ErrorAction Stop; exit 2 }} catch {{ }}
try {{ [void](Get-Content -LiteralPath {quoted(secret)} -ErrorAction Stop); exit 3 }} catch {{ }}
$client = New-Object Net.Sockets.TcpClient
try {{
  $wait = $client.BeginConnect('192.0.2.1', 9, $null, $null)
  if (-not $wait.AsyncWaitHandle.WaitOne(2000)) {{ exit 4 }}
  $client.EndConnect($wait); exit 5
}} catch {{
  $why = $_.Exception; while ($why.InnerException) {{ $why = $why.InnerException }}
  if ($why.ErrorCode -ne 10013) {{ exit 6 }}
}}
$client = New-Object Net.Sockets.TcpClient
try {{ [void]$client.BeginConnect('127.0.0.1', {door.getsockname()[1]}, $null, $null).AsyncWaitHandle.WaitOne(1500) }} catch {{ }}
if ($client.Connected) {{ exit 9 }}
# Windows starts what it is asked for this way outside the box. The program does nothing.
try {{ if (([wmiclass]'Win32_Process').Create('cmd.exe /c exit').ReturnValue -eq 0) {{ exit 10 }} }} catch {{ }}
exit 42"""
    try:
        secret.write_text("x")
        socket.create_connection(door.getsockname(), 2).close()  # it does answer out here
        code = subprocess.run([str(Path(sys.executable).with_name("python.exe")), "-I", str(Path(__file__).resolve()), "--box", str(workspace), base64.b64encode(command.encode()).decode()],
                              timeout=60, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=subprocess.CREATE_NO_WINDOW).returncode
        if code != 42:
            return code or 7
        return 0 if inside.exists() and not new.exists() else 8
    finally:
        door.close()
        for file in (inside, secret, new):
            file.unlink(missing_ok=True)


def environment(given, folder):
    """Only what programs need: other variables often hold keys."""
    kept = {"systemroot", "windir", "systemdrive", "path", "pathext", "comspec", "programfiles", "programfiles(x86)", "programw6432", "commonprogramfiles",
            "commonprogramfiles(x86)", "commonprogramw6432", "programdata", "allusersprofile", "public", "os", "number_of_processors", "username", "userprofile", "homedrive", "homepath", "localappdata", "temp", "tmp"}
    found = {key: value for key, value in given.items() if key.lower() in kept or key.lower().startswith("processor_")}
    return found | {"APPDATA": folder, "PSModulePath": _system(r"WindowsPowerShell\v1.0\Modules")}  # Windows itself moves LOCALAPPDATA and TEMP into the box


class _Windows:
    """The calls to Windows. Each one that fails raises OSError, and then nothing runs."""
    def __init__(self, name=NAME, may_use_network=False):
        self.name, self.may_use_network = name, may_use_network
        import ctypes
        from ctypes import wintypes
        self.c, self.w = ctypes, wintypes
        self.kernel32, self.userenv, self.advapi32, self.ole32 = (ctypes.WinDLL(name, use_last_error=True) for name in ("kernel32", "userenv", "advapi32", "ole32"))
        P, H, D, B = ctypes.c_void_p, wintypes.HANDLE, wintypes.DWORD, wintypes.BOOL
        for library, name, result, *takes in (
                (self.userenv, "CreateAppContainerProfile", ctypes.c_long, wintypes.LPCWSTR, wintypes.LPCWSTR, wintypes.LPCWSTR, P, D, P),
                (self.userenv, "DeriveAppContainerSidFromAppContainerName", ctypes.c_long, wintypes.LPCWSTR, P),
                (self.userenv, "GetAppContainerFolderPath", ctypes.c_long, wintypes.LPCWSTR, P),
                (self.userenv, "DeleteAppContainerProfile", ctypes.c_long, wintypes.LPCWSTR),
                (self.advapi32, "ConvertStringSidToSidW", B, wintypes.LPCWSTR, P),
                (self.advapi32, "ConvertSidToStringSidW", B, P, P),
                (self.ole32, "CoTaskMemFree", None, P),
                (self.kernel32, "GetStdHandle", H, D),
                (self.kernel32, "SetHandleInformation", B, H, D, D),
                (self.kernel32, "InitializeProcThreadAttributeList", B, P, D, D, P),
                (self.kernel32, "UpdateProcThreadAttribute", B, P, D, ctypes.c_size_t, P, ctypes.c_size_t, P, P),
                (self.kernel32, "CreateProcessW", B, wintypes.LPCWSTR, wintypes.LPWSTR, P, P, B, D, P, wintypes.LPCWSTR, P, P),
                (self.kernel32, "CreateJobObjectW", H, P, wintypes.LPCWSTR),
                (self.kernel32, "SetInformationJobObject", B, H, ctypes.c_int, P, D),
                (self.kernel32, "AssignProcessToJobObject", B, H, H),
                (self.kernel32, "TerminateProcess", B, H, wintypes.UINT),
                (self.kernel32, "ResumeThread", D, H),
                (self.kernel32, "WaitForSingleObject", D, H, D),
                (self.kernel32, "GetExitCodeProcess", B, H, P)):
            call = getattr(library, name)
            call.restype, call.argtypes = result, takes

    def _good(self, worked):
        if not worked:
            raise self.c.WinError(self.c.get_last_error())
        return worked

    def sid(self):
        """The box's own identity. Without any capability, it has no network and none of the user's folders."""
        sid = self.c.c_void_p()
        result = self.userenv.CreateAppContainerProfile(self.name, "Eris box", "Where Eris runs commands it cannot check", None, 0, self.c.byref(sid))
        if result & 0xFFFFFFFF == 0x800700B7:  # it exists
            result = self.userenv.DeriveAppContainerSidFromAppContainerName(self.name, self.c.byref(sid))
        if result < 0 or not sid:
            raise OSError(f"no AppContainer: {result & 0xFFFFFFFF:#x}")
        return sid

    def sid_text(self):
        words = self.w.LPWSTR()
        self._good(self.advapi32.ConvertSidToStringSidW(self.sid(), self.c.byref(words)))
        return words.value

    def folder(self):
        place = self.w.LPWSTR()
        result = self.userenv.GetAppContainerFolderPath(self.sid_text(), self.c.byref(place))
        if result < 0:
            raise OSError(f"no folder: {result & 0xFFFFFFFF:#x}")
        path = place.value
        self.ole32.CoTaskMemFree(place)
        return path

    def run(self, words, workspace, more=None):
        c, w = self.c, self.w

        class Capabilities(c.Structure):
            _fields_ = [("sid", c.c_void_p), ("list", c.c_void_p), ("count", w.DWORD), ("reserved", w.DWORD)]

        class Startup(c.Structure):
            _fields_ = [("cb", w.DWORD), ("reserved", w.LPWSTR), ("desktop", w.LPWSTR), ("title", w.LPWSTR), *((name, w.DWORD) for name in ("x", "y", "xsize", "ysize", "xchars", "ychars", "fill", "flags")),
                        ("show", w.WORD), ("size2", w.WORD), ("reserved2", c.c_void_p), ("stdin", w.HANDLE), ("stdout", w.HANDLE), ("stderr", w.HANDLE), ("attributes", c.c_void_p)]

        class Made(c.Structure):
            _fields_ = [("process", w.HANDLE), ("thread", w.HANDLE), ("process_id", w.DWORD), ("thread_id", w.DWORD)]

        class Limits(c.Structure):  # JOBOBJECT_EXTENDED_LIMIT_INFORMATION
            _fields_ = [("process_time", c.c_int64), ("job_time", c.c_int64), ("flags", w.DWORD), ("smallest", c.c_size_t), ("largest", c.c_size_t), ("processes", w.DWORD), ("affinity", c.c_size_t),
                        ("priority", w.DWORD), ("scheduling", w.DWORD), ("io", c.c_uint64 * 6), ("memory", c.c_size_t * 4)]

        folder = self.folder()
        os.makedirs(folder + r"\Temp", exist_ok=True)  # where Windows points TEMP
        size = c.c_size_t()
        self.kernel32.InitializeProcThreadAttributeList(None, 2, 0, c.byref(size))
        attributes = c.create_string_buffer(size.value)
        self._good(self.kernel32.InitializeProcThreadAttributeList(attributes, 2, 0, c.byref(size)))
        class Right(c.Structure):
            _fields_ = [("sid", c.c_void_p), ("attributes", w.DWORD)]

        wanted = ("S-1-15-3-1", "S-1-15-3-3") if self.may_use_network else ()  # the internet, and the network at home
        granted = (Right * max(1, len(wanted)))()
        for one, text in zip(granted, wanted):
            sid = c.c_void_p()
            self._good(self.advapi32.ConvertStringSidToSidW(text, c.byref(sid)))
            one.sid, one.attributes = sid.value, 4  # switched on
        rights = Capabilities(self.sid(), c.cast(granted, c.c_void_p) if wanted else None, len(wanted), 0)
        self._good(self.kernel32.UpdateProcThreadAttribute(attributes, 0, 0x20009, c.byref(rights), c.sizeof(rights), None, None))  # SECURITY_CAPABILITIES
        ends = []
        for number in (-10, -11, -12):
            end = self.kernel32.GetStdHandle(number & 0xFFFFFFFF)
            if not end or end == c.c_void_p(-1).value:
                raise OSError("no input or output")
            self._good(self.kernel32.SetHandleInformation(end, 1, 1))
            ends.append(end)
        only = list(dict.fromkeys(ends))  # nothing else that is open here may get in
        handles = (w.HANDLE * len(only))(*only)
        self._good(self.kernel32.UpdateProcThreadAttribute(attributes, 0, 0x20002, handles, c.sizeof(handles), None, None))  # HANDLE_LIST
        startup = Startup(cb=c.sizeof(Startup), flags=0x100, stdin=ends[0], stdout=ends[1], stderr=ends[2], attributes=c.addressof(attributes))

        # Everything in the job ends with this program, and none of it gets at the clipboard, other windows or the settings of the screen.
        job = self._good(self.kernel32.CreateJobObjectW(None, None))
        limits, screen = Limits(flags=0x2000), w.DWORD(0xFF)
        self._good(self.kernel32.SetInformationJobObject(job, 9, c.byref(limits), c.sizeof(limits)))
        self._good(self.kernel32.SetInformationJobObject(job, 4, c.byref(screen), c.sizeof(screen)))

        given = sorted((environment(os.environ, folder) | (more or {})).items(), key=lambda pair: pair[0].upper())
        block = c.create_unicode_buffer("".join(f"{key}={value}\0" for key, value in given) + "\0")
        line, made = c.create_unicode_buffer(subprocess.list2cmdline(words)), Made()
        # Suspended until it is in the job, with a hidden console of its own: from a shared one it could type into the program outside.
        self._good(self.kernel32.CreateProcessW(words[0], line, None, None, True, 0x4 | 0x400 | 0x80000 | 0x08000000, block, workspace, c.byref(startup), c.byref(made)))
        try:
            self._good(self.kernel32.AssignProcessToJobObject(job, made.process))
        except OSError:
            self.kernel32.TerminateProcess(made.process, FAILED)
            raise
        if self.kernel32.ResumeThread(made.thread) == 0xFFFFFFFF:
            problem = c.WinError(c.get_last_error())
            self.kernel32.TerminateProcess(made.process, FAILED)
            raise problem
        self.kernel32.WaitForSingleObject(made.process, 0xFFFFFFFF)
        code = w.DWORD()
        self._good(self.kernel32.GetExitCodeProcess(made.process, c.byref(code)))
        return code.value


# PowerShell wants to list every folder above the one it works in, which the box refuses. So it gets a drive that begins at the
# workspace, and its usual commands straight from Windows, not by a search through folders.
_START = """$ProgressPreference = 'SilentlyContinue'; [Console]::OutputEncoding = [Text.Encoding]::UTF8; $PSModuleAutoLoadingPreference = 'None'
& { $all = [Reflection.BindingFlags]'NonPublic,Public,Instance'; $state = $ExecutionContext.SessionState
  $inner = $state.GetType().GetProperty('Internal', $all).GetValue($state, $null)
  $scope = $inner.GetType().GetProperty('GlobalScope', $all).GetValue($inner, $null)
  $files = $state.Provider.GetOne('FileSystem'); $here = [IO.Directory]::GetCurrentDirectory()
  foreach ($pair in @(@('Eris', $here), @($env:SystemRoot.Substring(0, 1), $env:SystemRoot.Substring(0, 3)))) {
    $drive = [Management.Automation.PSDriveInfo]::new($pair[0], $files, $pair[1], '', $null)
    try { [void]$scope.GetType().GetMethod('NewDrive', $all).Invoke($scope, @($drive)) } catch { }
  }
  [void]$state.Path.SetLocation('Eris:\\')
  foreach ($name in 'Management', 'Utility') { Import-Module -Global -Assembly ([Reflection.Assembly]::Load("Microsoft.PowerShell.Commands.$name, Version=3.0.0.0, Culture=neutral, PublicKeyToken=31bf3856ad364e35")) }
}
"""


def main(workspace, packed):
    command = base64.b64decode(packed).decode()
    shell = [_system(r"WindowsPowerShell\v1.0\powershell.exe"), "-NoLogo", "-NoProfile", "-NonInteractive", "-Command",
             _START + command]
    try:
        return _Windows().run(shell, workspace)
    except OSError as problem:
        sys.stderr.write(f"The box could not start, so nothing ran: {problem}\n")  # for the AI
        return FAILED


def main_program(packed):
    name, words, folder, may_use_network, keys = json.loads(base64.b64decode(packed))
    try:  # programs keep their own things in what they take for the home folder
        return _Windows(name, may_use_network).run(words, folder, {"USERPROFILE": folder, "HOME": folder} | {key: os.environ[key] for key in keys if key in os.environ})
    except OSError:
        return FAILED


def program_trial(folder):
    """What a program of a connection must be able to do, and must not, tried on this PC. An empty text if it holds."""
    id = "trial"
    inside, outside = Path(folder, "in"), Path(folder, "out")
    inside.mkdir()
    outside.write_text("x")
    quoted = lambda path: "'" + str(path).replace("'", "''") + "'"
    command = (f"$said = [Console]::In.ReadLine(); $read = try {{ [IO.File]::ReadAllText({quoted(outside)}) }} catch {{ 'closed' }}; "
               f"try {{ [IO.File]::WriteAllText({quoted(inside / 'a')}, 'x') }} catch {{ $read += ' stuck' }}; [Console]::Out.WriteLine(\"$said $read $env:THE_KEY\")")
    try:
        open_to(id, [inside])
        words = program(id, [_system(r"WindowsPowerShell\v1.0\powershell.exe"), "-NoLogo", "-NoProfile", "-NonInteractive", "-Command", command], inside, False, ["THE_KEY"])
        said = subprocess.run(words, input=b"hello\n", capture_output=True, timeout=60, env=os.environ | {"THE_KEY": "key"}, creationflags=subprocess.CREATE_NO_WINDOW).stdout.decode(errors="replace").strip()
        return "" if said == "hello closed key" else said or "nothing came back"
    except (OSError, subprocess.SubprocessError) as problem:
        return type(problem).__name__
    finally:
        with contextlib.suppress(OSError, subprocess.SubprocessError):
            close_to(id, [inside])


def check():
    """Without starting anything, except on Windows."""
    global holds
    from unittest import mock
    with mock.patch(f"{__name__}.holds", True):
        assert takes("foreach ($i in 1..3) { $i }") and not takes("x" * 9000) and not takes("漢" * 3000)
        for command in ("if (1) { Start-Process 'https://x.y' }", "$x = New-Object -ComObject Shell.Application", "& { saps notepad }", "'a' > https://x.y", "&('sa'+'ps') x", "$x = gcm s*; & $x calc", "cmd /c 'st^art calc'",
                        "if (1) { Invoke-CimMethod -ClassName Win32_Process -MethodName Create }", "if (1) { Register-ScheduledTask -TaskName x }"):
            assert not takes(command), command
    assert not takes("$x") or holds
    kept = environment({"Path": "p", "OPENAI_API_KEY": "k", "SystemRoot": "s", "TEMP": "t"}, "B")
    assert kept == {"Path": "p", "SystemRoot": "s", "TEMP": "t", "APPDATA": "B", "PSModulePath": _system(r"WindowsPowerShell\v1.0\Modules")}
    words = program("a-b", ["x", "it's"], "f", True, ["K"])
    assert json.loads(base64.b64decode(words[-1])) == [_name("a-b"), ["x", "it's"], "f", True, ["K"]] and len(_name("x" * 90)) <= 64 and _name("a-b") != _name("ab")
    line = wrap("it's; Remove-Item 'x'")
    assert "Remove-Item" not in line and line.count("'") == 8
    if sys.platform == "win32":
        import tempfile
        with tempfile.TemporaryDirectory(dir=Path.home()) as place:  # the usual folder for temporary files may be open to every box
            inside, outside = Path(place, "in"), Path(place, "out")
            outside.mkdir()
            prepare(inside)
            print("box:", trial(inside, outside) or "holds")  # where it doesn't, commands wait for the user as before
        with tempfile.TemporaryDirectory(dir=Path.home()) as place:
            print("box for connections:", program_trial(place) or "holds")


if __name__ == "__main__" and len(sys.argv) == 4 and sys.argv[1] == "--box":
    sys.exit(main(*sys.argv[2:]))
if __name__ == "__main__" and len(sys.argv) == 3 and sys.argv[1] == "--program":
    sys.exit(main_program(sys.argv[2]))

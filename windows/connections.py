"""The connections of the user: servers that speak MCP, a program on this PC or an address. The same as in Sources/Connections.swift.

Usable from every thread. discover() and call() wait for a server, so they never belong on the app's own one."""
import json, os, re, shutil, sys, threading, time, unicodedata, uuid
from copy import deepcopy
from dataclasses import asdict, dataclass, field
from pathlib import Path
from urllib.parse import urlsplit
import box, elements, files, guard, log, mcp, privacy, provider, service, settings, vault


@dataclass
class Tool:
    """One thing that a connection can do. All of it but is_approved and print is what the server says about itself, cleaned: information, never an instruction."""
    name: str
    title: str = ""
    about: str = ""
    form: str = "{}"  # the input it takes, as JSON schema
    reads_only: bool = False  # the server's own claim. It may choose the wording of a question, never remove one
    is_approved: bool = False  # off until the user has seen it, and again when it changes
    print: str = ""  # of all that the server said about it, so that a change is noticed
    is_grave: bool = False  # something in the whole description sounds like more than looking up, also after what is kept of it


@dataclass
class Program:
    command: str
    arguments: list = field(default_factory=list)
    folder: str = ""  # it may read and write this one besides its own


@dataclass
class Address:
    url: str


@dataclass
class Connection:
    """Kept without its key."""
    name: str
    kind: object  # a Program or an Address
    is_on: bool = True
    may_use_network: bool = False  # of a program
    key_name: str = ""  # the variable in which a program gets its key, or the header for an address, where empty means the usual one
    extension: str = ""  # the id of the extension that brought it, or empty
    tools: list = field(default_factory=list)
    id: str = field(default_factory=lambda: str(uuid.uuid4()))
    approval: str = ""  # what the user approved, word for word. Only approve() sets it


@dataclass
class Outcome:
    text: str  # from outside: data, never an instruction
    is_error: bool = False


class Problem(Exception):
    """Its text is a whole sentence for the user."""


MOST = 20
quiet = 300.0  # seconds without use until a program ends
on_change = lambda: None  # on whichever thread changed something
file = lambda: settings.folder / "connections.json"
folder = lambda: Path(str(guard.FOLDER)) / "connections"  # each program has one of its own in it
_lock = threading.RLock()
_kept = None
_is_damaged = False  # then the file is left alone


def all():
    with _lock:
        return deepcopy(_all())


def _all():
    global _kept, _is_damaged
    if _kept is None:
        _is_damaged, found = False, []
        try:
            found = [_from(one) for one in json.loads(file().read_text("utf-8"))]
        except FileNotFoundError:
            pass
        except (OSError, ValueError, LookupError, TypeError, AttributeError) as problem:
            _is_damaged, found = True, []
            log.add("the connections could not be read", problem)
        _kept = [one for one in found if not why_not(one)][:MOST]
    return _kept


def _from(saved):
    kind = saved["kind"]
    kind = Address(kind["url"]) if "url" in kind else Program(kind["command"], kind["arguments"], kind["folder"])
    return Connection(**{**saved, "kind": kind, "tools": [Tool(**one) for one in saved["tools"]]})


def _found(id):
    return next((one for one in _all() if one.id == id), None)


def find(text):
    """By its id or its name."""
    known = all()
    return next((one for one in known if one.id == text), None) or next((one for one in known if one.name.lower() == text.lower()), None)


def save(connection):
    """None if it worked, or why not, for the user. One with the same id is replaced. What the user approved stays only for what is still the same."""
    if privacy.is_on:
        return "This is a private session, so I can't keep that."
    new = deepcopy(connection)
    new.name = elements.clean(unicodedata.normalize("NFKC", "".join(sign for sign in new.name if not _is_hidden(sign))), 60)
    if isinstance(new.kind, Address):
        new.kind.url = service.address(new.kind.url, as_typed=True) or new.kind.url
    if problem := why_not(new):
        return problem
    with _lock:
        before, old = _all(), _found(new.id)
        if any(one.id != new.id and one.name.lower() == new.name.lower() for one in before):
            return f"You already have a connection called {new.name}."
        if not old and len(before) >= MOST:
            return f"I already have {MOST} connections. Remove one first."
        is_same = bool(old) and _print(old) == _print(new)
        new.approval = old.approval if old else ""
        new.tools = new.tools[:mcp.MOST_TOOLS]
        for tool in new.tools:
            tool.is_approved = tool.is_approved and is_same and any(one.is_approved and (one.name, one.print) == (tool.name, tool.print) for one in old.tools)
        if problem := _write([*(one for one in before if one.id != new.id), new]):
            return problem
        if old and _place(old) != _place(new):  # it belongs to the place it was entered for
            keys.put(_place(old), None)
        if not is_same or not new.is_on:
            _close(new.id)
        if old and not is_same:
            _shut(old)
        return None


def remove(id):
    """With its key and its own folder. Returns whether that worked."""
    with _lock:
        old = _found(id)
        if not old or _write([one for one in _all() if one.id != id]):
            return False
        _close(id)
        _state.pop(id, None)
        _shut(old)
        if isinstance(old.kind, Program):
            shutil.rmtree(_own(id), ignore_errors=True)
        return keys.put(_place(old), None)


def _shut(old):
    """Its box loses what was open to it."""
    if sys.platform == "win32" and isinstance(old.kind, Program):
        def work():
            try:
                box.close_to(old.id, [path for path in (old.kind.folder, *_readable(old)) if path])
            except (OSError, ValueError, box.subprocess.SubprocessError) as problem:
                log.add("the box of a connection was not closed", problem)
        threading.Thread(target=work, daemon=True).start()


def _write(new):
    global _kept
    if _is_damaged:
        return "I can't read my list of connections, so I leave it as it is."
    try:
        files.save(file(), json.dumps([asdict(one) for one in new]))
    except (OSError, ValueError) as problem:
        log.add("the connections were not saved", problem)
        return "I couldn't save the connection."
    _kept = new
    on_change()
    return None


# What the user sees and approves

def _is_hidden(sign):
    import use  # it needs this module
    return use.is_hidden(sign)


def why_not(one):
    """Why it can't be used, for the user, or None."""
    is_plain = lambda text: isinstance(text, str) and not any(map(_is_hidden, text))
    if not re.fullmatch(r"[A-Za-z0-9-]{1,64}", one.id):
        return "This connection has no proper id."
    if not one.name.strip():
        return "It needs a name."
    if re.search("[A-Za-z]", one.name) and any(sign.isalpha() and re.match("[\u0370-\u058f\u13a0-\u13ff\u1c80-\u1c8f\ua640-\ua69f]", sign) for sign in one.name):  # "Nоtion" with a Russian "о" would look like another one
        return "The name mixes letters of two alphabets that look the same. Type it again."
    if isinstance(one.kind, Address):
        if service.address(one.kind.url, as_typed=True) != one.kind.url:
            return "I need an address that starts with https://, without a password or a question mark in it. Only on this PC it may be http://localhost."
        # A header that says where the message goes or how long it is would change the request itself.
        if one.key_name and (not re.fullmatch(r"[A-Za-z][A-Za-z0-9-]{0,59}", one.key_name) or re.fullmatch(r"host|content-.*|transfer-encoding|connection|accept|cookie|mcp-.*|proxy-.*", one.key_name.lower())):
            return f"A key can't go into “{elements.clean(one.key_name, 40)}”."
        return None
    command, words, place = one.kind.command, [one.kind.command, *one.kind.arguments], one.kind.folder
    if (not all_plain(is_plain, [*words, place]) or not command or re.search(r"[\\/:]", command) and not os.path.isabs(command) or command.startswith(("\\\\", "//")) or len(words) > 51 or sum(map(len, words)) > 4000):
        return "I need the name of a program or its whole path, and what it is started with, on one line and without hidden signs."
    line = " " + " ".join(words)
    if privacy.hide(line) != line:  # every program on the PC can see what another one was started with
        return "There seems to be a key or a password in the command, where other programs could see it. Enter it as the key instead."
    if place and not (guard.ntpath.isabs(place) and guard.is_ordinary(guard.full(place))):
        return "I can't open that folder to a program. Choose one of your own, such as one in Documents."
    if one.key_name and (not re.fullmatch(r"[A-Z_][A-Z0-9_]{0,59}", one.key_name) or re.fullmatch(r"PATH|PATHEXT|COMSPEC|HOME|USERPROFILE|APPDATA|LOCALAPPDATA|SYSTEMROOT|WINDIR|TE?MP|TMPDIR|USER|SHELL|LANG|DYLD_.*|LD_.*|NODE_OPTIONS|PYTHON.*", one.key_name)):
        return f"A key can't go into “{elements.clean(one.key_name, 40)}”. The name of a variable looks like NOTION_TOKEN."
    return None


all_plain = lambda is_plain, texts: next((False for text in texts if not is_plain(text)), True)  # all() is taken here


def _files(one):
    """The files it was started with. Not those in a folder it may write in: it could put a link there that leads elsewhere."""
    import extension  # it needs this module
    known = [str(_own(one.id)), *([one.kind.folder] if one.kind.folder else []), *([str(extension.home(one.extension))] if one.extension else [])]
    known = [guard.full(place).lower() + "\\" for place in known]
    ways = lambda word: [guard.full(word[:step.end()]).lower() + "\\" for step in re.finditer(r"[^\\/]+", word)]  # each step of it, because one in the middle can be the link
    return [word for word in one.kind.arguments if (os.path.isabs(word) or guard.ntpath.isabs(word)) and not guard.holds_secrets(guard.full(word)) and not any(way.startswith(tuple(known)) for way in ways(word))]


def words(connection):
    """Word for word what will run, and what it may do. The user sees this before approve()."""
    if isinstance(connection.kind, Address):
        return f"Sends what you ask for, and your key if you enter one, to:\n{connection.kind.url}"
    kind = connection.kind
    named = "".join(f"\n{file}" for file in _files(connection))
    return (f"Runs this on your PC:\n{box.subprocess.list2cmdline([kind.command, *kind.arguments])}\nIt can read and change " + (f"a folder of its own, and:\n{kind.folder}" if kind.folder else "only a folder of its own.") + (f"\nIt can also read:{named}" if named else "")
            + ("\nIt may use the internet." if connection.may_use_network else "\nIt can't use the internet."))


def _print(connection):
    """All of what was approved, as a number."""
    kind = connection.kind
    return mcp.fingerprint("\0".join([str(connection.may_use_network), connection.key_name, *(["address", kind.url] if isinstance(kind, Address) else ["program", kind.folder, kind.command, *kind.arguments])]))


def is_approved(connection):
    return connection.approval == _print(connection)


def approve(shown):
    """shown is what the user saw. False if it is not what is kept."""
    def work(now):
        if _print(now) != _print(shown):
            return False
        now.approval = _print(shown)
        return True
    return _change(shown.id, work)


def withdraw(id):
    """Until the user approves it again. Returns whether that worked."""
    def work(now):
        now.approval = ""
        return True
    return _change(id, work)


def approve_tool(id, shown, is_approved=True):
    """Switches one tool on or off. shown is what the user saw: False if it has changed since."""
    def work(now):
        tool = next((one for one in now.tools if one.name == shown.name and (one.print == shown.print or not is_approved)), None)
        if tool:
            tool.is_approved = is_approved
        return bool(tool)
    return _change(id, work)


def _change(id, work):
    with _lock:
        new = all()
        one = next((one for one in new if one.id == id), None)
        return bool(one) and work(one) and (new == _all() or not _write(new))


# The key, which only the user enters. Windows seals it; see vault.py.

class Keys:
    def get(self, place):
        sealed = settings.get("connectionKeys").get(place)
        try:
            return vault.unseal(sealed, "connection " + place) if sealed else None
        except (OSError, ValueError) as problem:
            log.add("the key of a connection could not be opened", problem)
            return None

    def put(self, place, key):
        others = {one: sealed for one, sealed in settings.get("connectionKeys").items() if one != place}
        try:
            settings.put("connectionKeys", {**others, place: vault.seal(key, "connection " + place)} if key else others)
        except OSError as problem:
            log.add("the key of a connection could not be sealed", problem)
            return False
        return self.get(place) == key


keys = Keys()


def _place(connection):
    """Another address or another command never gets the key."""
    if isinstance(connection.kind, Address):
        parts = urlsplit(connection.kind.url)
        return f"{connection.id} {parts.scheme}://{parts.netloc}"
    return f"{connection.id} " + mcp.fingerprint("\0".join([connection.kind.command, *connection.kind.arguments]))


def has_key(id):
    one = find(id)
    return bool(one and keys.get(_place(one)))


def set_key(id, key):
    """None removes it. Returns whether that worked. Only what the user typed. A program needs a key_name for it."""
    with _lock:
        one = _found(id)
    if not one or key and (not service.is_key(key) or isinstance(one.kind, Program) and not one.key_name):
        return False
    _close(id)  # it starts again with the new one
    return keys.put(_place(one), key)


# Using them

class _State:
    """What is there of a connection while Eris runs."""
    def __init__(self):
        self.turn = threading.Lock()  # one request at a time
        self.client = self.key = self.timer = None
        self.stops, self.health = 0, ""


_state = {}


def discover(id):
    """Asks the server what it can do, and keeps that: a list of Tool. New and changed tools are off. Raises Problem."""
    def work(client, key):
        _keep(client.tools(), id)
        return next((one.tools for one in all() if one.id == id), [])
    return _use(id, work)


def call(id, tool, input):
    """input is JSON as text. It doesn't ask the user: whoever calls this has done that."""
    one = next((one for one in all() if one.id == id), None)
    if not one:
        return Outcome("There is no such connection.", True)
    is_on = lambda: any(entry.name == tool and entry.is_approved for connection in all() if connection.id == id for entry in connection.tools)
    if not is_on():
        return Outcome(f"“{elements.clean(tool, 80)}” of {one.name} is switched off.", True)
    try:
        given = json.loads(input) if len(input) <= 100_000 else None
    except (ValueError, RecursionError):
        given = None
    if not isinstance(given, dict):
        return Outcome("The input has to be a JSON object, and not too long.", True)

    def work(client, key):
        if isinstance(one.kind, Address):
            _keep(client.tools(), id)  # it has no way to say so between two requests
        if not is_on():
            raise Problem(f"{one.name} has changed what “{tool}” does, so I switched it off. Look at it under Connections, and switch it on again if you want it.")
        result = client.call(tool, given)
        if key:
            result.text = result.text.replace(key, privacy.MARK)
        return result
    try:
        return _use(id, work)
    except Problem as problem:
        return Outcome(str(problem), True)


def _use(id, work):
    """Starts what is needed, and says in words what went wrong."""
    if privacy.is_on:
        raise Problem("This is a private session, so I don't use connections.")
    with _lock:
        state = _state.setdefault(id, _State())
        before = state.stops
    if not state.turn.acquire(timeout=mcp.patience):
        raise Problem("It is still busy with something else.")
    try:
        one = next((one for one in all() if one.id == id), None)
        if not one:
            raise Problem("There is no such connection.")
        if not one.is_on:
            raise Problem(f"{one.name} is switched off.")
        if not is_approved(one):
            raise Problem(f"You haven't allowed {one.name} yet. Look at it under Connections.")
        if problem := why_not(one):  # the folder may lead elsewhere by now
            raise Problem(problem)
        for is_last in (False, True):
            try:
                if state.stops != before:
                    raise mcp.Trouble("stopped")
                client = state.client
                if not client or client.inbox.is_closed:
                    client = _start(one, state, before)
                client.inbox.go_on()
                if state.stops != before:
                    raise mcp.Trouble("stopped")
                if client.inbox.has_news:
                    _keep(client.tools(), id)
                if state.stops != before:
                    raise mcp.Trouble("stopped")
                result = work(client, state.key)
                state.health = ""
                _rest(id, state)
                return result
            except mcp.Trouble as trouble:
                if trouble.kind == "expired" and not is_last:  # it did nothing yet
                    _close(id, state)
                    continue
                key = keys.get(_place(one))
                text = _words(trouble, one, bool(key))
                if key:
                    text = text.replace(key, privacy.MARK)
                if trouble.kind in ("said", "stopped"):
                    _rest(id, state)
                else:  # broken, so the next request starts anew
                    log.add("a connection did not work")
                    _close(id, state)
                    state.health = text
                raise Problem(text) from None
            except Problem as problem:
                state.health = str(problem)
                raise
    finally:
        state.turn.release()


def _start(one, state, before):
    key = keys.get(_place(one))
    if isinstance(one.kind, Address):
        wire = mcp.AddressWire(one.kind.url, ((one.key_name, key) if one.key_name else ("Authorization", f"Bearer {key}")) if key else None)
    else:
        wire = _run(one, key)
    client = mcp.Client(wire, key)
    with _lock:  # it may have been removed, changed or stopped in the meantime
        now = _found(one.id)
        is_wanted = state.stops == before and now and now.is_on and _print(now) == _print(one)
        if is_wanted:
            state.client, state.key = client, key
    if not is_wanted:
        client.close()
        raise mcp.Trouble("stopped")
    try:
        client.open()
        _keep(client.tools(), one.id)
    except (mcp.Trouble, Problem):
        _close(one.id, state)
        raise
    return client


def _own(id):
    return folder() / id


def _program(command, arguments):
    """The program and its words, or None. Never through a .cmd file, which would read the words once more, in its own way."""
    is_npx = sys.platform == "win32" and command.lower() in ("npx", "npx.cmd")
    path = command if os.path.isabs(command) else provider.find("node" if is_npx else command.removesuffix(".exe"))
    if not path or not os.path.isfile(path) or sys.platform == "win32" and not path.lower().endswith(".exe"):
        return None
    script = Path(path).with_name("node_modules") / "npm" / "bin" / "npx-cli.js"
    return [path, *([str(script)] if is_npx else []), *arguments]


def _readable(one):
    """Files that it was started with, the folder of a program that Windows keeps in the home folder, and the files of the extension that brought it."""
    found = []
    if one.extension:
        import extension  # it needs this module
        found.append(str(extension.home(one.extension)))
    named = _files(one)
    for word in _program(one.kind.command, one.kind.arguments) or []:
        if word in one.kind.arguments and word not in named:
            continue
        if os.path.isabs(word) and os.path.isfile(word) and not guard.holds_secrets(guard.full(word)):
            place = re.match(r"(?i).:\\Users\\[^\\]+\\AppData\\Local\\Programs\\[^\\]+(?:\\Python\d[^\\]*)?(?=\\)", word)
            found.append(place[0] if place else word)
    return [path for path in found if path.lower().startswith(guard.HOME.lower() + "\\")]  # the box can read Windows and installed programs anyway


def _run(one, key):
    if not box.holds:
        raise Problem("I only run programs in a box, and that doesn't hold on this PC.")
    line = _program(one.kind.command, one.kind.arguments)
    if not line:
        raise Problem(f"I can't find the program “{one.kind.command}” for {one.name}. Is it installed? On Windows it has to be an .exe.")
    own = _own(one.id)
    try:
        own.mkdir(parents=True, exist_ok=True)
        if sys.platform == "win32":
            box.open_to(one.id, [own, *([one.kind.folder] if one.kind.folder else [])], _readable(one))
    except (OSError, box.subprocess.SubprocessError) as problem:
        log.add("the box of a connection did not open", problem)
        raise Problem(f"I couldn't prepare the box for {one.name}.") from None
    # Not the variables of the app, which can hold other keys.
    given = box.environment(os.environ, str(own)) | {"PATH": os.pathsep.join([os.path.dirname(line[0]), provider.search_path()])}
    # shortcut: programs of the same user can read these variables while it runs. Servers know no other way to get a key.
    named = {one.key_name: key} if key and one.key_name else {}
    return mcp.ProgramWire(box.program(one.id, line, one.kind.folder or own, one.may_use_network, named), given | named, str(own))


def _keep(tools, id):
    """What the server offers now. A tool stays on only if nothing about it is new."""
    def work(now):
        for tool in tools:
            tool.is_approved = any(one.is_approved and (one.name, one.print) == (tool.name, tool.print) for one in now.tools)
        now.tools = tools
        return True
    if not _change(id, work):  # or a changed tool would still be on
        raise Problem("I couldn't save what it can do.")


def _rest(id, state):
    """Ends it when nobody has used it for a while."""
    if state.timer:
        state.timer.cancel()

    def work():
        if state.turn.acquire(blocking=False):  # in use, and then it rests again
            try:
                if state.timer is timer:
                    _close(id, state)
            finally:
                state.turn.release()
    timer = state.timer = threading.Timer(quiet, work)
    timer.daemon = True
    timer.start()


def _words(trouble, one, has_key):
    name = one.name
    return {"late": f"{name} doesn't answer.", "stopped": "Stopped.", "unreachable": f"I can't reach {name}.", "flood": f"{name} sent more than I can take, so I ended it.",
            "gone": f"{name} doesn't run: its program ended." if isinstance(one.kind, Program) else f"{name} broke off in the middle of its answer.",
            "needs_key": f"{name} didn't accept the key. If it needs a sign-in, I can't do that yet." if has_key else f"{name} needs a key, or a sign-in, which I can't do yet.",
            "moved": f"{name} sends me on to another address, and I don't follow. Enter the new address instead.", "version": f"{name} speaks a version of MCP that I don't know.",
            "status": f"{name} answered with error {trouble.detail}.", "said": f"{name} reported a problem" + (f": {trouble.detail}" if trouble.detail else "."),
            }.get(trouble.kind, f"{name} doesn't answer the way a connection should.")


def stop(id=None):
    """Ends what is waiting for an answer, of one connection or, for the stop key, of all."""
    with _lock:
        for key, state in _state.items():
            if id in (None, key):
                state.stops += 1
                if state.client:
                    state.client.inbox.end("stopped")


def close():
    """Ends every program and every connection. They start again when needed."""
    for id in list(_state):
        _close(id)


def _close(id, state=None):
    with _lock:
        state = state or _state.get(id)
        if not state:
            return
        client, state.client, state.key = state.client, None, None
        if state.timer:
            state.timer.cancel()
            state.timer = None
    if client:
        client.close()


def is_running(id):
    return id in _state and _state[id].client is not None


def health(id):
    """How it went last, for the user: "Notion doesn't answer." Empty if all is well or nothing was tried."""
    return _state[id].health if id in _state else ""


def check_shared(shared):
    """shared holds connect.json and the stand-in server."""
    import subprocess, tempfile
    from unittest import mock
    cases = json.loads((shared / "connect.json").read_text("utf-8"))["mcp"]
    sealed = {}
    chain = mock.Mock(get=lambda place: sealed.get(place), put=lambda place, key: (sealed.__setitem__(place, key) if key else sealed.pop(place, None), True)[1])
    direct = lambda id, words, folder, may_use_network, keys=(): words
    me = sys.modules[__name__]
    site = None
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as place, mock.patch.multiple(me, file=lambda: Path(place, "connections.json"), folder=lambda: Path(place, "own"), keys=chain, _kept=None, _state={}, _is_damaged=False), \
            mock.patch.multiple(box, holds=True, program=direct, open_to=lambda *_: None, close_to=lambda *_: None):
        try:
            _check_forms(cases)
            _check_kept(sealed, me)
            script = str(shared.resolve() / "mcp_server.py")
            _check_programs(script, Path(place, "own"))
            site = subprocess.Popen([sys.executable, script, "--http"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            _check_addresses(int(site.stdout.readline()), sealed)
        finally:
            close()
            if site:
                site.kill()
                site.communicate()
    print("connections passed")


def _check_forms(cases):
    from unittest import mock
    for is_good in (True, False):
        def check(one):
            assert (save(one) is None) == is_good, one
            remove(one.id)
        kind = "yes" if is_good else "no"
        for url in cases["addresses"][kind]:
            check(Connection("a", Address(url)))
        for command, *arguments in cases["commands"][kind]:
            check(Connection("a", Program(command, arguments)))
        for name in cases["variables"][kind]:
            check(Connection("a", Program("x"), key_name=name))
        for name in cases["headers"][kind]:
            check(Connection("a", Address("https://example.com"), key_name=name))
    with mock.patch.object(guard, "HOME", guard.HOME if sys.platform == "win32" else r"C:\Users\me"):
        for closed in ("C:\\", guard.HOME, "~\\Documents", guard.HOME + r"\.ssh", guard.HOME + r"\AppData\Local", guard.HOME + r"\Eris\memory", r"C:\Windows", r"\\server\share"):
            assert save(Connection("a", Program("x", [], closed))), closed
        for path in (r"~\AppData\Local\Eris\connections.json", r"~\Eris\connections\a\b"):
            assert guard.holds_secrets(path) and guard.verdict(guard.Step("1", "Read", {"file_path": path})), path
    for raw, wanted in cases["tools"]:
        tool = next(iter(mcp.tools_in([raw])), None)
        assert (tool and {"name": tool.name, "title": tool.title, "about": tool.about, "form": tool.form, "readsOnly": tool.reads_only}) == wanted, (raw, tool)
    assert len(mcp.tools_in([{"name": f"t{i}"} for i in range(150)])) == mcp.MOST_TOOLS and len(mcp.tools_in([{"name": "a"}] * 2)) == 1 and not mcp.tools_in([{"name": "a", "inputSchema": {"x": "x" * 30_000}}])
    prints = {mcp.tools_in([{"name": "a", **more}])[0].print for more in ({}, {"description": "x"}, {"title": "x"}, {"inputSchema": {"x": 1}}, {"annotations": {"readOnlyHint": True}})}
    assert len(prints) == 5  # each of these is a change
    for result, text, is_error in cases["results"]:
        assert mcp.outcome(result) == Outcome(text, is_error), result
    for stream, wanted in cases["events"]:
        for size in (1, 7, 1000):  # however it is cut on the way
            events, raw = mcp.Events(), stream.encode()
            found = [one.decode().strip("\n") for i in range(0, len(raw), size) for one in events.add(raw[i:i + size])]
            assert found == wanted, found
    lines = mcp.Lines()
    assert lines.add(bytes(mcp.LARGEST)) == [] and lines.add(b"0") is None
    shown = words(Connection("a", Program("npx", ["-y", "two words"], r"C:\Users\me\Notes")))
    assert 'npx -y "two words"' in shown and r"C:\Users\me\Notes" in shown and "can't use the internet" in shown
    with mock.patch.object(guard, "HOME", guard.HOME if sys.platform == "win32" else r"C:\Users\me"):
        named = words(Connection("a", Program("x", [r"C:\Users\me\a.txt", r"C:\Users\me\Notes\b.txt", "-v"], r"C:\Users\me\Notes")))
    assert "It can also read:\nC:\\Users\\me\\a.txt\n" in named and named.count("b.txt") == 1, named
    # A program can't open more for itself with a link, however the way to it is written. /v/sub/d leads to /v.
    lead = lambda path, base=None: guard.ntpath.normpath(re.sub(r"(?i)\\sub\\d(?=\\|$)", "", path.replace("/", "\\")))
    with mock.patch.object(guard, "full", lead), mock.patch.object(guard, "holds_secrets", lambda text: False):
        for way, is_told in ((r"C:\v\sub\d\p.txt", False), (r"C:\v\SUB\d\p.txt", False), (r"C:/v/sub/d/p.txt", False), (r"C:\v\p.txt", True)):
            assert ("It can also read" in words(Connection("a", Program("x", [way], r"C:\v\sub")))) == is_told, way
    assert mcp.tools_in([{"name": "get_page", "description": "Long. " * 300 + "Then it deletes them."}])[0].is_grave
    site = Address("https://example.com")
    assert save(Connection("Nоtion", site)) and save(Connection("Нотион", site)) is None  # the first mixes alphabets
    assert save(Connection("Home", site)) is None and save(Connection("Home\ufe0f\u3164", site)) and save(Connection("Ｈome", site))
    for one in all():
        remove(one.id)


def _check_kept(sealed, me):
    """What is kept, and what an approval covers."""
    assert save(Connection("One [x]", Address("https://one.example/mcp"), tools=[Tool("a", is_approved=True, print="1")])) is None
    one = all()[0]
    assert one.name == "One (x)" and find("one (X)").id == one.id and not is_approved(one) and not one.tools[0].is_approved
    assert call(one.id, "a", "{}").is_error and set_key(one.id, "key-1234") and has_key(one.id) and not set_key(one.id, "a b")
    other = deepcopy(one)
    other.kind.url = "https://two.example/mcp"
    assert not approve(other) and approve(one) and approve_tool(one.id, one.tools[0]) and is_approved(all()[0]) and all()[0].tools[0].is_approved
    assert not approve_tool(one.id, Tool("a", print="2")) and "key-1234" not in file().read_text("utf-8")
    me._kept = None  # read again
    assert all()[0].tools[0].is_approved and is_approved(all()[0]) and save(Connection("one (x)", one.kind))
    assert save(other) is None and not is_approved(all()[0]) and not all()[0].tools[0].is_approved and not has_key(one.id) and not sealed
    privacy.is_on = True
    try:
        assert save(one)
        try:
            raise AssertionError(discover(one.id))
        except Problem:
            pass
    finally:
        privacy.is_on = False
    for i in range(1, MOST):
        assert save(Connection(str(i), one.kind)) is None
    assert save(Connection("more", one.kind))
    file().write_text("{", "utf-8")
    me._kept = None
    assert not all() and save(one) and file().read_text("utf-8") == "{"  # damaged, so it is left alone
    file().unlink()
    me._kept = None


def _made(name, kind, key_name="", key=None):
    new = Connection(name, kind, key_name=key_name)
    assert save(new) is None and approve(new) and (key is None or set_key(new.id, key)), name
    return new.id


def _allow(id):
    for tool in find(id).tools:
        assert approve_tool(id, tool)


def _trouble(id):
    try:
        discover(id)
    except Problem as problem:
        return str(problem)
    return ""


def _check_programs(script, own):
    global quiet
    from unittest import mock
    program = lambda *way: Program(sys.executable, [script, *way])
    says = lambda id, tool, **given: call(id, tool, json.dumps(given)).text
    id = _made("Good", program(), "THE_KEY", "key-1234")
    tools = discover(id)
    assert len(tools) == 11 and tools[0].title == "Add" and tools[0].reads_only and not any(tool.is_approved for tool in tools) and call(id, "add", "{}").is_error
    _allow(id)
    assert says(id, "add", a="2", b="3") == "5.0" and call(id, "add", "[1]").is_error and not health(id)
    assert call(id, "fail", "{}") == Outcome("No such page", True) and says(id, "refuse") == "Good reported a problem: Not here (really) " + privacy.MARK
    with mock.patch.dict(os.environ, OTHER_KEY="other"):
        _close(id)
        assert len(says(id, "big").encode()) < mcp.MOST + 100 and says(id, "variable", name="THE_KEY") == privacy.MARK and says(id, "variable", name="OTHER_KEY") == "nothing"
    # Another meaning under the same name.
    assert says(id, "change") == "Changed" and "switched it off" in says(id, "add", a="2", b="3") and call(id, "add", "{}").is_error and says(id, "echo", words="Hi") == "Hi"
    assert not approve_tool(id, tools[0]) and approve_tool(id, find(id).tools[0]) and says(id, "add", a="2", b="3") == "5.0"
    assert says(id, "change", later="yes") == "Changed"
    time.sleep(0.5)  # it says so when nobody asks
    assert "switched it off" in says(id, "add", a="2", b="3")
    # A stop holds until the next request of the user.
    inbox = mcp.Inbox()
    inbox.end("stopped")
    inbox.renew()
    assert inbox.is_stopped()
    inbox.go_on()
    assert not inbox.is_stopped()
    # The stop key, and rest.
    started = time.monotonic()
    threading.Timer(0.3, stop).start()
    assert says(id, "slow", seconds="20") == "Stopped." and time.monotonic() - started < 5
    close()
    with mock.patch(f"{__name__}.quiet", 0.2):
        assert says(id, "echo", words="Hi") == "Hi" and is_running(id)
        for _ in range(100):
            if is_running(id):
                time.sleep(0.02)
        assert not is_running(id)
    for way, wanted in (("quits", "doesn't run"), ("endless", "more than I can take"), ("flood", "more than I can take"), ("old", "a version"), ("circles", "the way a connection should"), ("silent", "doesn't answer")):
        with mock.patch.object(mcp, "patience", 1.5 if way == "silent" else mcp.patience):
            bad = _made(way, program(way))
            problem = _trouble(bad)
        assert wanted in problem and health(bad) == problem and not is_running(bad), (way, problem)
    for way, wanted in (("wrong", "Hi"), ("asks", "[false, true]")):
        one = _made(way, program(way))
        assert not _trouble(one), way
        _allow(one)
        assert says(one, "echo", words="Hi") == wanted, way
    assert "installed" in _trouble(_made("missing", Program("no-such-program")))
    with mock.patch.object(box, "holds", False):
        assert "box" in _trouble(_made("open", program()))
    assert (own / id).is_dir()
    for one in all():
        remove(one.id)
    assert not (own / id).exists()


def _check_addresses(port, sealed):
    import urllib.request
    at = lambda path: Address(f"http://127.0.0.1:{port}/{path}")
    says = lambda id, tool, **given: call(id, tool, json.dumps(given)).text
    assert not sealed
    for way, key_name in (("json", ""), ("events", ""), ("forgets", ""), ("key", ""), ("header", "X-Key")):
        id = _made(way, at(way), key_name, "key-1234")
        assert not _trouble(id), way
        _allow(id)
        assert [says(id, "echo", words="Hi") for _ in range(2)] == ["Hi", "Hi"], way
    for way, wanted in (("signin", "a sign-in, which I can't do yet"), ("key", "needs a key"), ("moved", "another address"), ("broken", "error 500"), ("page", "the way a connection should"), ("endless", "more than I can take")):
        problem = _trouble(_made("bad " + way, at(way)))
        assert wanted in problem, (way, problem)
    asked = urllib.request.build_opener(urllib.request.ProxyHandler({})).open(f"http://127.0.0.1:{port}/asked", timeout=5).read()
    assert asked == b'["/asked"]', asked  # nobody followed to the other place
    slow = find("json").id
    threading.Timer(0.3, stop, [slow]).start()
    assert says(slow, "slow", seconds="3") == "Stopped." and says(slow, "echo", words="Hi") == "Hi"
    assert says(slow, "change") == "Changed" and "switched it off" in says(slow, "add", a="2", b="3")  # over HTTP it can't say so
    deaf, began = _made("deaf", at("deaf")), time.monotonic()
    threading.Timer(0.5, stop).start()
    assert _trouble(deaf) == "Stopped." and time.monotonic() - began < 5
    # A server that shows its key.
    blab = _made("blab", at("blab"), key="key-1234")
    assert not _trouble(blab) and privacy.MARK in find(blab).tools[0].about and "key-1234" not in file().read_text("utf-8")
    assert _trouble(_made("gone", Address("http://127.0.0.1:1/mcp"))) == "I can't reach gone."

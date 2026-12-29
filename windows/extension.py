"""Skills and connections that somebody made for others: a folder or a zip file with an extension.json. See docs/EXTENSIONS.md. The same as in Sources/Extension.swift.

It can only ask. What it uses has to stand in its permissions, or it is refused; and whether something may happen is still decided by guard.py,
by the approval of each skill and connection, and each time a tool is used."""
import json, os, re, stat
from dataclasses import dataclass
from urllib.parse import urlsplit
import connections, forge, guard, memory, reader, service, skill, updates, wakeword

Problem = skill.Problem
FORMAT, MANIFEST = "eris-extension", "extension.json"
MOST_FILES, LARGEST = 200, 10_000_000  # bytes, packed and unpacked
SYSTEM = "windows"
_TOO_LARGE = f"It is too large: an extension can have {MOST_FILES} files and {LARGEST // 1_000_000} MB."


@dataclass
class Setting:
    """Something only the user knows, such as where a folder is."""
    name: str
    question: str
    is_folder: bool
    value: str


def home(id):
    """Where the files of an extension are kept. A program finds them there by {{extension}}."""
    import extensions
    return extensions.folder() / id


def origin(id):
    """Of its skills, in forge.py."""
    return "extension:" + id


# The files

def read(place):
    """A folder, its extension.json or a zip file, read into memory: {name: bytes}. Nothing is unpacked before all of it has been checked."""
    place = os.path.abspath(place)
    if not os.path.exists(place):
        raise Problem("It isn't there.")
    room, found = LARGEST, {}
    if os.path.isdir(place) or os.path.basename(place) == MANIFEST:
        root = place if os.path.isdir(place) else os.path.dirname(place)
        for name, there in places(_names(root)).items():
            found[name] = _content(os.path.join(root, *there.split("/")), room)
            room -= len(found[name])
        return found
    if os.path.getsize(place) > LARGEST:
        raise Problem(_TOO_LARGE)
    try:
        with open(place, "rb") as file:
            packed = reader._Zip(file)
            if packed.is_odd:
                raise Problem("It holds a link, or two files with one name.")
            for name, there in places(packed.names).items():
                found[name] = packed.part(there)
                room -= len(found[name])
                if room < 0:
                    raise Problem(_TOO_LARGE)
    except reader.Trouble as trouble:
        raise Problem(f"I can't open it: {trouble}.") from None
    except OSError:
        raise Problem(f"I'm not allowed to open “{os.path.basename(place)}”.") from None
    return found


def _is_link(path):
    return os.path.islink(path) or os.path.isjunction(path)


def _names(root, folder="", depth=0):
    try:
        names = sorted(os.listdir(os.path.join(root, folder)))
    except OSError:
        raise Problem("I'm not allowed to open its folder.") from None
    found = []
    for name in names:
        if name.startswith("."):
            continue
        path = os.path.join(root, folder, name)
        if _is_link(path) or not (os.path.isdir(path) or os.path.isfile(path)):
            raise Problem(f"“{folder}{name}” is a link or something else that isn't a file.")
        if not os.path.isdir(path):
            found.append(folder + name)
        elif depth < 8:
            found += _names(root, folder + name + "/", depth + 1)
        else:
            raise Problem(_TOO_LARGE)
        if len(found) > MOST_FILES:
            raise Problem(_TOO_LARGE)
    return found


def _content(path, most):
    name = os.path.basename(path)
    try:
        with open(os.open(path, os.O_RDONLY | getattr(os, "O_BINARY", 0) | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0)), "rb") as file:  # it may have become a link by now
            if not stat.S_ISREG(os.fstat(file.fileno()).st_mode):
                raise Problem(f"“{name}” can't be read.")
            data = file.read(most + 1)
    except OSError:
        raise Problem(f"I'm not allowed to open “{name}”.") from None
    if len(data) > most:
        raise Problem(_TOO_LARGE)
    return data


def places(names):
    """Which files count, by what they will be called: {name: what it is called now}. Whatever could land outside its folder, or on top of another file, is refused."""
    kept = []
    for name in names:
        parts = name.split("/")
        if len(parts) > 1 and not parts[-1]:
            parts.pop()
        if re.search(r"[\\:]", name) or any(part in ("", ".", "..") for part in parts):
            raise Problem(f"“{memory.clean(name)}” leads out of its folder.")
        if name.endswith("/") or parts[0] == "__MACOSX" or any(part.startswith(".") for part in parts):
            continue  # a folder, or what a Mac adds to a zip file
        if len(parts) > 8 or not all(map(_is_name, parts)):
            raise Problem(f"“{memory.clean(name)}” isn't a good name for a file. Use letters without accents, digits, spaces and . _ -")
        kept.append(parts)
    if len(kept) > MOST_FILES:
        raise Problem(_TOO_LARGE)
    around = ""  # a zip file often holds one folder with everything in it
    if kept and [MANIFEST] not in kept and all(parts[0] == kept[0][0] and len(parts) > 1 for parts in kept):
        around, kept = kept[0][0] + "/", [parts[1:] for parts in kept]
    if [MANIFEST] not in kept:
        raise Problem(f"There is no {MANIFEST} in it.")
    seen, found = {}, {}
    for parts in kept:
        for end in range(1, len(parts) + 1):
            name, is_file = "/".join(parts[:end]), end == len(parts)
            if (other := seen.get(name.lower())) and (is_file or other[1] or other[0] != name):
                raise Problem(f"“{name}” and “{other[0]}” would be the same file on some computers.")
            seen[name.lower()] = (name, is_file)
        found["/".join(parts)] = around + "/".join(parts)
    return found


def _is_name(name):
    """Good on every system. Windows has names of its own that mean devices."""
    return bool(re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9 _.+()\-]{0,79}", name)) and name[-1] not in ". " and not re.fullmatch(r"(?:con|prn|aux|nul|com\d|lpt\d) *(?:\..*)?", name, re.I)


# Reading

def _line(box, key, most, needed=False):
    text = box.text(key, most, needed)
    if "\n" in text:
        raise Problem(f"“{key}” in {box.name} has to be one line.")
    return text


def _is_version(text):
    return bool(re.fullmatch(r"[0-9]{1,5}(?:\.[0-9]{1,5}){1,2}", text))


def folder(typed):
    """One of the user's own folders, as it is really called, or None. Not one that holds nearly everything."""
    typed = typed.strip()
    if not re.match(r"~[\\/]|[A-Za-z]:[\\/]", typed) or ".." in typed or "{{" in typed:
        return None
    place = guard.full(typed)
    return place if guard.is_ordinary(place) and len(place.rstrip("\\")) > 3 else None  # not a whole disk


def address(typed):
    """Encrypted, unless it stays on this computer. No password in it, and nothing after a question mark. None if it won't do."""
    typed = typed.strip().rstrip("/")
    if len(typed) > 400 or not re.fullmatch(r"https?://[A-Za-z0-9.\-]+(?::[0-9]{1,5})?(?:/[A-Za-z0-9._~/\-]*)?", typed):
        return None
    try:
        parts = urlsplit(typed)
        parts.port
    except ValueError:
        return None
    return typed if parts.scheme == "https" or service.is_this_pc(parts.hostname) else None


class Extension:
    """Strict, as with a skill: a word that isn't known could be a permission with a typing mistake."""

    def __init__(self, files, answers=None, eris=None, is_kept=False):
        self.files, self.missing = files, None  # missing: what the user has to fill in first. Until then the rest is empty
        self.programs, self.hosts, self.folders, self.skills, self.connections, self.keys = [], [], [], [], [], {}  # keys: what kind of key a connection needs
        answers, eris = answers or {}, eris or updates.version()
        whole = skill._Box(self._json(MANIFEST, f"Its {MANIFEST} can't be read."), "the extension")
        if whole.json.get("format") != FORMAT:
            raise Problem("That isn't an extension for Eris.")
        # First, because a newer Eris may know words that this one doesn't.
        needs = whole.box("needs")
        least, only = (needs.text("eris", 20), needs.text("system", 10)) if needs else ("", "")
        if least and not _is_version(least):
            raise Problem("“eris” in its needs has to look like 1.9.0.")
        if not is_kept:
            if least and eris != "0" and updates.is_newer(least, eris):
                raise Problem(f"It needs Eris {least}, and this is {eris}. Update Eris first.")
            if only not in ("", "mac", "windows"):
                raise Problem("“system” in its needs is “mac” or “windows”. For both, leave it out.")
            if only and only != SYSTEM:
                raise Problem("It is for the Mac, not for Windows." if only == "mac" else "It is for Windows, not for the Mac.")
        if needs:
            needs.only("eris", "system")
        self.other = {name: data for name, data in files.items() if name != "extension.json"}
        whole.only("format", "id", "name", "version", "author", "about", "needs", "settings", "permissions", "skills", "connections")
        self.id, self.name, self.version, self.author, self.about = (_line(whole, key, most, needed=True) for key, most in (("id", 40), ("name", 60), ("version", 20), ("author", 80), ("about", 400)))
        if not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", self.id) or not _is_name(self.id):
            raise Problem("Its id can have small letters, digits and single hyphens.")
        if not _is_version(self.version):
            raise Problem("Its version has to look like 1.0.0.")
        self.origin = origin(self.id)
        self.settings = [self._setting(box, answers) for box in whole.boxes("settings", 5)]
        if len({one.name for one in self.settings}) != len(self.settings):
            raise Problem("Two settings have the same name.")
        values = {}
        for one in self.settings:
            values[one.name] = folder(one.value) if one.is_folder else address(one.value)
            if values[one.name] is None:
                self.missing = ("Choose the folder first. It can't be your whole home folder or one with settings in it." if one.is_folder
                                else "Fill in the address first. It has to start with https://, unless it is on this PC.")
                return
        box = skill._Box(_filled(whole.json, {**values, "extension": str(home(self.id))}), "the extension")
        self._ask(box.box("permissions"))
        self._used = set()
        for path in box.texts("skills", 20, 200):
            self.other.pop(path, None)  # what no skill shows
            self._bring_skill(path, _filled(self._json(path, f"The skill “{path}” isn't there, or can't be read."), values), is_kept)
        for one in self.skills:
            self._check_skill(one, only)
        for one in box.boxes("connections", 5):
            self._bring_connection(one)
        if not self.skills and not self.connections:
            raise Problem("It brings no skill and no connection.")
        for kind, asked in (("program", self.programs), ("site", self.hosts), ("folder", self.folders)):
            if (what := next((one for one in asked if (kind, one) not in self._used), None)) is not None:
                raise Problem(f"It asks for the {kind} “{what}”, but nothing in it uses that.")

    def _json(self, path, problem):
        data = self.files.get(path)
        try:
            found = json.loads(data) if data is not None and len(data) < 200_000 else None
        except (ValueError, RecursionError):
            found = None
        if not isinstance(found, dict):
            raise Problem(problem)
        return found

    @staticmethod
    def _setting(box, answers):
        box.only("name", "question", "kind", "value")
        name, kind = box.text("name", 30, needed=True), box.text("kind", 10, needed=True)
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*", name) or name == "extension" or name in skill._TAKEN:
            raise Problem(f"“{name}” can't be the name of a setting.")
        if kind not in ("folder", "address"):
            raise Problem("The kind of a setting is “folder” or “address”.")
        return Setting(name, _line(box, "question", 200, needed=True), kind == "folder", answers[name] if name in answers else _line(box, "value", 400))

    def _ask(self, asked):
        """What it asks for."""
        if not asked:
            return
        asked.only("programs", "hosts", "folders")
        self.programs = asked.texts("programs", 10, 1000)
        if wrong := next((one for one in self.programs if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._+\-]{0,59}", one)), None):
            raise Problem(f"“{wrong[:100]}” in its permissions isn't the name of a program. Programs that come along can't be started by themselves.")
        for one in asked.texts("hosts", 10, 400):
            host = ((urlsplit(one).hostname or "") if address(one) else one).lower()
            if not re.fullmatch(r"localhost|[a-z0-9\-]+(?:\.[a-z0-9\-]+)+", host):
                raise Problem(f"“{one}” in its permissions isn't one site. Name each site in full, such as api.example.com.")
            self.hosts.append(host)
        for one in asked.texts("folders", 10, 400):
            if not (place := folder(one)):
                raise Problem(f"“{one}” in its permissions is too much, or private. Name the folder it needs, such as ~/Documents/Notes.")
            self.folders.append(place)

    def _use(self, what, of, kind, who):
        if what not in of:
            raise Problem(f"{who} uses the {kind} “{what[:100]}”, which isn't in its permissions.")
        self._used.add((kind, what))

    def _bring_skill(self, path, found, is_kept):
        try:
            new = skill.read(found, is_kept)
        except Problem as problem:
            raise Problem(f"{path}: {problem}") from None
        if "\n" in new.name:
            raise Problem(f"{path}: the name has to be one line.")
        words = set(map(wakeword.words, new.phrases))
        if any(one.id == new.id or words & set(map(wakeword.words, one.phrases)) for one in self.skills):
            raise Problem("Two of its skills have the same name or start with the same words.")
        self.skills.append(new)

    def _check_skill(self, one, only):
        """Whether all that it uses is in the permissions."""
        who = f"The skill “{one.name}”"

        def inside(path):
            if re.fullmatch(r"\{\{\s*(?:item|file|files)\s*\}\}", path):
                return
            full = guard.full(path).lower() + "\\"
            place = None if ".." in path or skill.placeholders(path) else next((place for place in self.folders if full.startswith(place.lower() + "\\")), None)
            if not place:
                raise Problem(f"{who} uses “{path[:100]}”, which isn't in the folders of its permissions.")
            self._used.add(("folder", place))
        if one.event and one.event.kind == "file":
            inside(one.event.place)
        for step in [*one.steps, *(back for step in one.steps for back in step.undo)]:
            if step.act == "run":
                if not only:
                    raise Problem(f"{who} has a command line, which can't be the same on the Mac and on Windows. Name the “system” in its needs.")
                if not (parts := guard.split(skill.fill(step.text, lambda name: "x", is_command=True))):
                    raise Problem(f"{who} has a command line in which I can't tell what it starts. Keep it simple.")
                for program, *_ in parts:
                    self._use(next((name for name in self.programs if name.lower().removesuffix(".exe") == program), program), self.programs, "program", who)
            elif step.act in ("move", "copy"):
                inside(step.text)
                inside(step.to)
            elif step.act == "use" and not any(wakeword.words(other.name) == wakeword.words(step.text) for other in self.skills):
                raise Problem(f"{who} uses the skill “{step.text}”, which doesn't come with it.")
            if re.match(r"~|/|[A-Za-z]:[\\/]", step.each):
                inside(step.each)
            for site in re.findall(r"https?://([^/\s'\"?#\\]*)", step.text + " " + step.each, re.I):
                self._use(re.sub(r":\d+$", "", site.lower()), self.hosts, "site", who)
            self._used |= {("folder", place) for place in self.folders if place in step.text}

    def _bring_connection(self, one):
        name, is_program = _line(one, "name", 40, needed=True), "program" in one.json
        who, id = f"The connection “{name}”", f"{self.id}-{skill.id_for(name)}"[:64]
        if not re.fullmatch(r"[a-z0-9\-]+", id):
            raise Problem(f"{who} needs a name with plain letters and digits.")
        if is_program == ("address" in one.json):
            raise Problem(f"{who} needs a “program” or an “address”.")
        one.only("name", "keyName", "key", *(("program", "arguments", "folder", "network") if is_program else ("address",)))
        if is_program:
            program, arguments, place = _line(one, "program", 60, needed=True), one.texts("arguments", 30, 1000), _line(one, "folder", 400)
            self._use(program, self.programs, "program", who)
            if any("\n" in argument for argument in arguments):
                raise Problem(f"“arguments” in {one.name} have to be one line each.")
            for path in arguments:
                full = guard.full(path).lower() + "\\"
                if not (os.path.isabs(path) or guard.ntpath.isabs(path)) or full.startswith(guard.full(str(home(self.id))).lower() + "\\"):
                    continue
                inside = None if ".." in path else next((known for known in self.folders if full.startswith(known.lower() + "\\")), None)
                if not inside:
                    raise Problem(f"{who} uses “{path[:100]}”, which isn't in the folders of its permissions.")
                self._used.add(("folder", inside))
            if place:
                place = folder(place) or place
                self._use(place, self.folders, "folder", who)
            new = connections.Connection(name, connections.Program(program, arguments, place), may_use_network=one.flag("network"), id=id)
        else:
            typed = _line(one, "address", 400, needed=True)
            if not (url := address(typed)):
                raise Problem(f"{who}: “{typed}” won't do. An address has to start with https://, unless it is on this computer.")
            self._use(urlsplit(url).hostname, self.hosts, "site", who)
            new = connections.Connection(name, connections.Address(url), id=id)
        new.key_name, new.extension = _line(one, "keyName", 60), self.id
        if new.key_name and not re.fullmatch(r"[A-Za-z][A-Za-z0-9_\-]*", new.key_name):
            raise Problem(f"“keyName” in {one.name} isn't right.")
        if key := _line(one, "key", 200):
            self.keys[id] = key
            if is_program and not new.key_name:
                raise Problem(f"{who} needs a “keyName”: the variable in which the program gets its key.")
        if any(other.id == id for other in self.connections):
            raise Problem("Two of its connections have the same name.")
        self.connections.append(new)

    # In plain words

    @property
    def pieces(self):
        """Everything it is and wants, piece by piece, so that an update can show what is new: [(title, text)]"""
        return [*((f"The skill “{one.name}”", one.words.replace(" [that skill isn't approved yet]", "")) for one in self.skills),
                *((f"The connection “{one.name}”", connections.words(one) + (f"\nIt needs a key, which you enter yourself under its name: {self.keys[one.id]}" if one.id in self.keys else "")) for one in self.connections),
                *((f"It starts the program “{one}”", "") for one in self.programs), *((f"It goes to the site {one}", "") for one in self.hosts), *((f"It works in the folder {one}", "") for one in self.folders)]

    @property
    def words(self):
        """All of it, for the user to approve."""
        return "\n".join(f"{title}\n{text}\n" if text else f"{title}." for title, text in self.pieces) + ("\nEvery tool of a connection stays off until you have seen it." if self.connections else "")

    def news(self, old):
        """What an update changes."""
        before, now = dict(old.pieces), dict(self.pieces)
        return [*(f"New: {title}." if title not in before else f"Changed: {title}." for title, text in now.items() if before.get(title) != text), *(f"Gone: {title}." for title in before if title not in now),
                *([] if self.other == old.other else ["Changed: its other files."]),
                *([] if self.author == old.author else [f"It names another author: {self.author} instead of {old.author}."])]


def _filled(any, values, is_command=False):
    """Puts in what the user filled in. In a command line it is quoted, so it can't become a command."""
    if isinstance(any, str):
        return re.sub(r"\{\{\s*([\w\-]+)\s*\}\}", lambda hole: skill.fill(hole[0], values.get, is_command) if hole[1] in values else hole[0], any)
    if isinstance(any, list):
        return [_filled(one, values) for one in any]
    if isinstance(any, dict):
        return {key: _filled(value, values, key == "run") for key, value in any.items()}
    return any


def try_out(path):
    """`eris.py --check-extension <folder>`, for whoever makes one. Returns the exit code."""
    try:
        files = read(path)
        first = Extension(files)
        # For settings without a value of their own.
        samples = {one.name: (folder(one.value) or "~/Documents/Example") if one.is_folder else address(one.value) or "https://example.com" for one in first.settings}
        one = Extension(files, samples)
        if one.missing:
            raise Problem(one.missing)
        for new in one.connections:
            if wrong := connections.why_not(new):
                raise Problem(f"The connection “{new.name}”: {wrong}")
    except Problem as problem:
        print(f"This extension won't do. {problem}")
        return 1
    print(f"{one.name} {one.version} by {one.author}\n{one.about}\n\n{one.words}\n\nThis extension is fine: {len(files)} file{'' if len(files) == 1 else 's'}.")
    return 0

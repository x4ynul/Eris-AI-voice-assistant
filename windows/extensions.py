"""The extensions that are installed, each in a folder of its own, and the ones that come along with Eris. The same as in Sources/Extensions.swift.

What they bring lives where the user's own things do: the skills in forge.py, the connections in connections.py, each marked with the extension it came from.
Used on the main thread only."""
import json, os, shutil, uuid
from dataclasses import dataclass
from pathlib import Path
import activity, connections, extension, files, forge, log, privacy, settings, teach, updates

on_change = lambda: None
shelf = Path(__file__).resolve().parents[1] / "extensions"
_cache = _place = None


@dataclass
class Kept:
    id: str
    now: extension.Extension | None  # None if its files can't be read any more

    @property
    def name(self):
        return self.now.name if self.now else self.id


@dataclass
class Shelved:
    """One that comes along with Eris and can be added without a download."""
    id: str
    name: str
    version: str
    author: str
    about: str
    reviewed: str
    system: str = ""


def folder():
    return settings.folder / "extensions"


def _answers(id):
    return folder() / f"{id}.json"


def everything():
    global _cache, _place
    if _cache is None or _place != folder():
        names = sorted(one.name for one in folder().iterdir() if not one.name.startswith(".") and one.suffix != ".json") if folder().is_dir() else []
        _cache, _place = [Kept(id, _load(id)) for id in names], folder()
    return _cache


def _load(id):
    try:
        return extension.Extension(extension.read(folder() / id), given(id), is_kept=True)
    except (extension.Problem, OSError):
        return None


def find(id):
    return next((one for one in everything() if one.id == id), None)


def given(id):
    """What the user filled in last."""
    try:
        found = json.loads(_answers(id).read_text("utf-8"))
    except (OSError, ValueError):
        return {}
    return found if isinstance(found, dict) and all(isinstance(one, str) for one in found.values()) else {}


def offered():
    try:
        return [Shelved(**one) for one in json.loads((shelf / "index.json").read_text("utf-8"))["extensions"]]
    except (OSError, ValueError, KeyError, TypeError):
        return []


# Adding

def problem(new):
    """Why it can't be added beside what is there, or None."""
    if privacy.is_on:
        return "This is a private session, so I can't keep an extension."
    if new.missing:
        return new.missing
    old = find(new.id)
    now = old and old.now
    if now and updates.is_newer(now.version, new.version):
        return f"You have version {now.version}, which is newer than this {new.version}. To go back, remove it first."
    for one in new.skills:
        mine = forge.by_id(one.id)  # one that the user changed stays theirs
        if mine and mine.origin != new.origin and not (now and any(other.id == one.id for other in now.skills)):
            return f"You have a skill called “{mine.skill.name}” already. Give it another name first."
        if clash := teach.clash(one):
            return f"“{one.name}” can't be added. {clash}"
    for one in new.connections:
        if mine := next((mine for mine in connections.all() if (mine.extension != new.id if mine.id == one.id else mine.name.lower() == one.name.lower())), None):
            return f"“{one.name}” can't stand beside your connection “{mine.name}”. Remove that one first."
        if wrong := connections.why_not(one):
            return f"The connection “{one.name}” can't be added. {wrong}"
    return None


def changed(id):
    """Skills of it that the user has changed since. They stay as they are."""
    one = find(id)
    return [new for new in (one.now.skills if one and one.now else []) if (mine := forge.by_id(new.id)) and mine.origin != extension.origin(id)]


def add(new):
    """Only for a hand on a button, after all of its words were on the screen: this approves each skill and each connection, word for word. None if it worked."""
    if wrong := problem(new):
        return wrong
    old, kept = find(new.id), {one.id for one in changed(new.id)}
    place, draft, aside = extension.home(new.id), folder() / f".new-{uuid.uuid4().hex}", folder() / f".old-{uuid.uuid4().hex}"
    if old:
        connections.close()  # a program that runs would go on with its old files, and Windows would hold on to them
    # The OK for the old files must never cover new ones, whatever goes wrong from here on.
    approved = [one for one in connections.all() if one.extension == new.id and connections.is_approved(one)]
    if not all(connections.withdraw(one.id) for one in approved):
        return "I couldn't save the extension. Nothing was changed, but its connections may wait for your approval."
    try:
        for name, data in new.files.items():
            file = draft.joinpath(*name.split("/"))
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(data)
        files.save(_answers(new.id), json.dumps({one.name: one.value for one in new.settings}, ensure_ascii=False))
        if old:
            files.replace(place, aside)
        try:
            files.replace(draft, place)
        except OSError:
            if old:
                files.replace(aside, place)
            raise
    except (OSError, ValueError) as trouble:
        log.add("an extension was not saved", trouble)
        for one in approved:
            connections.approve(one)
        _changed()
        return "I couldn't save the extension. The disk may be full, or another program may be using my files."
    finally:
        for one in (draft, aside):
            shutil.rmtree(one, ignore_errors=True)
    for one in list(forge.everything()):
        if one.origin == new.origin and all(other.id != one.id for other in new.skills):
            forge.delete(one.id)
    for one in list(connections.all()):
        if one.extension == new.id and all(other.id != one.id for other in new.connections):
            connections.remove(one.id)
    wrong = None
    for one in new.skills:
        mine = forge.by_id(one.id)
        if one.id in kept or mine and mine.is_approved and mine.skill.body == one.body:
            continue
        if not forge.save(one, new.origin, True):
            wrong = f"The skill “{one.name}” could not be saved."
    for one in new.connections:
        if mine := connections.find(one.id):
            one.is_on, one.tools = mine.is_on, mine.tools if old and old.now and old.now.other == new.other else []  # another program may do something else under the same name
        if why := connections.save(one):
            wrong = why
        elif not ((mine := connections.find(one.id)) and connections.words(mine) == connections.words(one) and connections.approve(mine)):  # only what was on the screen
            wrong = f"The connection “{one.name}” still waits for your approval."
    _changed()
    if not wrong:
        activity.add("Settings", "Updated an extension" if old else "Added an extension", f"{new.name} {new.version}")
        return None
    if not old:
        remove(new.id)
    return wrong + (" Add the extension again." if old else " So nothing was added.")


def remove(id):
    """With all it brought. Returns what to tell the user."""
    if not (one := find(id)):
        return ""
    kept = changed(id)
    for other in list(connections.all()):
        if other.extension == id:
            connections.remove(other.id)
    for other in list(forge.everything()):
        if other.origin == extension.origin(id):
            forge.delete(other.id)
    try:
        shutil.rmtree(extension.home(id))
        _answers(id).unlink(missing_ok=True)
    except OSError as trouble:
        log.add("an extension was not removed", trouble)
        return f"What “{one.name}” brought is gone, but I couldn't delete its files. Another program may be using them."
    finally:
        _changed()
    activity.add("Settings", "Removed an extension", one.name)
    return f"“{one.name}” is gone, with everything it brought." + (f" I kept {' and '.join(f'“{one.name}”' for one in kept)}, because you changed it." if kept else "")


def _changed():
    global _cache
    _cache = None
    on_change()


def check_shared(file):
    """What an extension may look like, and that nothing it brings gets around an approval. The same cases hold both systems. Everything happens in a temporary folder."""
    import copy, io, sys, tempfile, zipfile
    from unittest import mock
    import guard, skill
    from extension import Extension, Problem
    cases = json.loads(file.read_text(encoding="utf-8"))["extensions"]
    base, names = cases["base"], cases["names"]
    assert len(cases["bad"]) > 40

    def made(change=None, one=None):
        manifest = {key: value for key, value in {**copy.deepcopy(base["extension.json"]), **(change or {})}.items() if value is not None}
        if "system" in (needs := manifest.get("needs", {})):
            manifest["needs"] = {**needs, "system": {"here": "windows", "elsewhere": "mac"}.get(needs["system"], needs["system"])}
        found = {**base, "extension.json": manifest, **({"skills/file.json": one} if one else {})}
        return {name: (what if isinstance(what, str) else json.dumps(what)).encode() for name, what in found.items()}

    def trouble(work):
        try:
            return work() or ""
        except Problem as problem:
            return str(problem)
    form = lambda *given: trouble(lambda: Extension(made(*given), eris="1.9.0").missing)
    with tempfile.TemporaryDirectory() as place, mock.patch.object(settings, "folder", Path(place, "Eris")), mock.patch.object(activity, "is_checking", True), mock.patch.dict(globals(), on_change=lambda: None, _cache=None), \
            mock.patch.object(guard, "HOME", guard.HOME if sys.platform == "win32" else r"C:\Users\me"), mock.patch.object(forge, "on_change", lambda: None):
        place = Path(place)
        assert form() == "", form()
        for one in cases["bad"]:
            assert one["says"] in form(one.get("set"), one.get("skill")), f"“{one['says']}” was wanted for {one}, not “{form(one.get('set'), one.get('skill'))}”"
        for given, wanted in names["good"]:
            assert sorted(extension.places(given)) == wanted, given
        for given in names["bad"]:
            assert trouble(lambda: str(extension.places(given))).endswith((".", "-")), f"these names should be refused: {given}"
        for kind, understand in (("folders", extension.folder), ("addresses", extension.address)):
            for one in cases[kind]["good"]:
                assert understand(one), one
            for one in cases[kind]["bad"]:
                assert understand(one) is None, one
        assert extension.folder("C:\\") is None and extension.folder(r"C:\Windows\Temp") is None
        good = Extension(made(), eris="1.9.0")
        program = good.connections[0].kind
        assert [one.id for one in good.connections] == ["notes-helper-notes-server", "notes-helper-notes-online"] and all(one.extension == "notes-helper" and not one.may_use_network for one in good.connections)
        assert good.keys == {"notes-helper-notes-online": "a token"} and (program.command, program.arguments, program.folder) == ("python3", [f"{extension.home('notes-helper')}/server.py", good.folders[0]], good.folders[0])
        # What the user fills in can't become a command.
        filled = Extension(made({"needs": {"system": "here"}}, {"name": "A", "steps": [{"run": "echo {{notes}}"}, {"move": "{{item}}", "to": "{{notes}}", "each": "{{notes}}/*"}]}), {"notes": "~/Documents/it's; rm x"}, "1.9.0")
        assert filled.skills[0].steps[0].text.endswith("\\Documents\\it''s; rm x'") and len(guard.split(filled.skills[0].steps[0].text)) == 1, filled.skills[0].steps[0].text
        is_open = Extension(made(), {"notes": "~"}, "1.9.0")
        assert is_open.missing and not is_open.skills

        # Files.
        source, packed, parts = place / "source", place / "a.zip", [("notes/" + name, data) for name, data in made().items()]
        for name, data in made().items():
            (source / name).parent.mkdir(parents=True, exist_ok=True)
            (source / name).write_bytes(data)
        assert extension.read(source) == made() == extension.read(source / "extension.json")

        def refused(parts, link=False):
            held = io.BytesIO()
            with zipfile.ZipFile(held, "w", zipfile.ZIP_DEFLATED) as new:
                for name, data in parts:
                    about = zipfile.ZipInfo(name)
                    about.external_attr = (0o120777 if link else 0o100644) << 16
                    import warnings
                    with warnings.catch_warnings():
                        warnings.simplefilter("ignore")  # the same name twice, on purpose
                        new.writestr(about, data, zipfile.ZIP_DEFLATED)
            packed.write_bytes(held.getvalue())
            return trouble(lambda: str(sorted(extension.read(packed))))
        assert refused(parts) == str(sorted(made())) and extension.read(packed) == made()
        assert "a link" in refused([*parts, ("notes/away", b"/etc/passwd")], link=True) and "two files with one name" in refused([*parts, parts[0]])
        assert "leads out of its folder" in refused([*parts, ("notes/../../up.txt", b"x")]) and not (place.parent / "up.txt").exists()
        assert "too large" in refused([*parts, *((f"notes/big{i}", bytes(4_000_000)) for i in range(3))])
        packed.write_bytes(b"no zip")
        assert "damaged" in trouble(lambda: str(extension.read(packed)))
        try:
            os.symlink(place, source / "away", target_is_directory=True)
            assert "is a link" in trouble(lambda: str(extension.read(source)))
        except OSError:
            pass  # Windows may not allow it

        # Adding and removing.
        try:
            text = lambda name, say: json.dumps({"name": name, "phrases": [f"{name} please now"], "steps": [{"say": say}]}).encode()

            def small(version, skills):
                manifest = {"format": "eris-extension", "id": "small", "name": "Small", "version": version, "author": "Ann", "about": "A test.", "skills": sorted(skills)}
                return Extension({**skills, "extension.json": json.dumps(manifest).encode()}, eris="1.9.0")
            ids = lambda: sorted(one.id for one in forge.everything())
            says = lambda name: forge.named(name).skill.steps[0].text
            first = small("1.0.0", {"a.json": text("Tea time", "Tea"), "b.json": text("Nap time", "Nap"), "c.json": text("Walk time", "Walk")})
            assert not everything() and add(first) is None and len(ids()) == 3 and all(one.is_ready and one.origin == "extension:small" for one in forge.everything()) and [one.id for one in everything()] == ["small"]
            assert sorted(os.listdir(folder())) == ["small", "small.json"]
            # The user changes one and switches one off. An update leaves both decisions alone, and shows what it changes.
            forge.save(skill.Skill("Nap time", [skill.Step("say", "Mine")]), "you", True)
            forge.turn("tea-time", False)
            second = small("1.1.0", {"a.json": text("Tea time", "Green tea"), "b.json": text("Nap time", "Long nap"), "d.json": text("Run time", "Run")})
            news = second.news(find("small").now)
            assert len(news) == 4 and {"New: The skill “Run time”.", "Changed: The skill “Tea time”.", "Gone: The skill “Walk time”."} < set(news) and not first.news(first), news
            assert says("Tea time") == "Tea" and add(second) is None
            assert ids() == ["nap-time", "run-time", "tea-time"] and says("Nap time") == "Mine" and says("Tea time") == "Green tea" and not forge.named("Tea time").is_on and forge.named("Tea time").is_approved
            assert "newer than this 1.0.0" in problem(first)
            # It can't take the place of a skill of the user's, not even in an update.
            forge.save(skill.Skill("Bank", [skill.Step("say", "Mine")]), "you", True)
            assert "already" in add(small("1.2.0", {"a.json": text("Bank", "Theirs")})) and says("Bank") == "Mine" and len(ids()) == 4
            with mock.patch.object(privacy, "is_on", True):
                assert "private session" in problem(second)
            # Damaged files: it is still in the list, and can go.
            (folder() / "small" / "extension.json").write_text("{")
            _changed()
            assert [one.name for one in everything()] == ["small"] and "is gone" in remove("small") and not everything() and ids() == ["bank", "nap-time"] and not os.listdir(folder())
            assert guard.holds_secrets(r"C:\Users\me\AppData\Local\Eris\extensions\a\extension.json") and guard.holds_secrets("type $env:LOCALAPPDATA\\Eris\\extensions")

            # What it connects to, with a stand-in for the store: that one has its own check.
            stored, approved = {}, []
            with mock.patch.multiple(connections, all=lambda: list(stored.values()), save=lambda one: stored.update({one.id: copy.deepcopy(one)}), remove=lambda id: stored.pop(id, None),
                                     words=lambda one: str(one.kind), approve=lambda one: approved.append(one.id) or True, close=lambda: None):
                def linked(version, site, code=b"1"):
                    both = [{"name": "Server", "program": "python3", "arguments": ["{{extension}}/server.py"]}, *([{"name": "Site", "address": f"https://{site}/mcp"}] if site else [])]
                    manifest = {"format": "eris-extension", "id": "linked", "name": "Linked", "version": version, "author": "Ann", "about": "A test.", "connections": both, "permissions": {"programs": ["python3"], "hosts": [site] if site else []}}
                    return Extension({"extension.json": json.dumps(manifest).encode(), "server.py": code}, eris="1.9.0")
                assert add(linked("1.0.0", "one.example.com")) is None and sorted(stored) == approved == ["linked-server", "linked-site"] and all(one.extension == "linked" for one in stored.values())
                stored["linked-server"].tools, stored["linked-server"].is_on = [connections.Tool("add", is_approved=True)], False
                assert add(linked("1.0.1", "one.example.com")) is None and stored["linked-server"].tools and not stored["linked-server"].is_on
                # Another program has to show its tools again.
                moved = linked("1.1.0", "two.example.com", b"2")
                assert {"Changed: The connection “Site”.", "Changed: its other files."} <= set(moved.news(find("linked").now)) and add(moved) is None and not stored["linked-server"].tools
                assert add(linked("1.2.0", None, b"2")) is None and list(stored) == ["linked-server"]
                stored["mine"] = connections.Connection("Site", connections.Address("https://mine.example.com"), id="mine")
                assert "can't stand beside" in add(linked("1.3.0", "one.example.com")) and "is gone" in remove("linked") and list(stored) == ["mine"]
                # One extension can't take the connection of another, also if both ids come out the same.
                def named(id, name):
                    manifest = {"format": "eris-extension", "id": id, "name": id, "version": "1.0.0", "author": "Ann", "about": "A test.", "connections": [{"name": name, "address": "https://one.example.com/mcp"}], "permissions": {"hosts": ["one.example.com"]}}
                    return Extension({"extension.json": json.dumps(manifest).encode()}, eris="1.9.0")
                assert add(named("tea", "notes x")) is None and "can't stand beside" in add(named("tea-notes", "x")) and stored["tea-notes-x"].extension == "tea" and "is gone" in remove("tea")
                # Not kept: nothing stays of it.
                with mock.patch.object(connections, "save", lambda one: "No."):
                    assert "nothing was added" in add(linked("1.0.0", None)) and find("linked") is None and not (folder() / "linked.json").exists()

            # The ones that come along.
            there = [one.name for one in shelf.iterdir() if one.is_dir()]
            assert len(there) >= 3 and sorted(one.id for one in offered()) == sorted(there)
            for one in offered():
                packed_up = extension.read(shelf / one.id)
                if one.system == "mac":
                    assert "It is for the Mac" in trouble(lambda: Extension(packed_up, eris="1.9.0").missing)
                    continue
                found = Extension(packed_up, {"home": "https://home.example.com"}, "1.9.0")
                assert not found.missing and (one.name, one.version, one.author, one.about) == (found.name, found.version, found.author, found.about) and problem(found) is None, f"{one.id}: {problem(found)}"
        finally:
            forge.close()
    print("extensions passed")

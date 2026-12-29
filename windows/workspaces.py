"""Which apps belong together, such as for a podcast: saved when the user says so, and opened again. Nothing is ever closed.
The same as in Sources/Workspaces.swift. Both have to pass "workspaces" in tests/chronos.json."""
import json, ntpath, os, re, subprocess, sys
import activity, chronos, guard, log, memory, places, privacy, quick, wakeword

on_change = lambda: None  # what shows them puts itself here


def everything():
    return chronos.everything("workspace")


def content(item):
    """{"format": 1, "apps": [{"id", "name", "program", "places"}], "before": the apps from before it was replaced, "folders": whole paths}, or None."""
    try:
        found = json.loads(item.body)
        return found if found["format"] == 1 and all(isinstance(folder, str) for folder in found.get("folders", ())) and all(isinstance(app[key], str) for app in found["apps"] for key in ("id", "name", "program")) else None
    except (ValueError, KeyError, TypeError):
        return None


def keep(item, inside):
    """None if it worked, or why not."""
    item.body = json.dumps(inside, ensure_ascii=False)
    problem = chronos.keep(item)
    on_change()
    return problem


def delete(item):
    done = chronos.delete([item.id])
    on_change()
    return done


# Understanding

_KIND, _MY = "(?:set ?up|work ?space)", "(?:(?:the|my|our) )?"
_OPEN = r"(?:this|(?:these|my|the)(?: open)? (?:apps|windows)|what(?: is| i have| i ve)?(?: got)? open)"
_THIS = f"(?:this|the|my)(?: current| whole)? {_KIND}"
_NEW = "(?:(?:the|my|our|a)(?: new)? )?"


def find(name, items):
    bare = lambda text: quick.plain(wakeword.words(text)).replace(" ", "")  # "pod cast"
    return next((item for item in items if bare(item.name) == bare(name)), None)


def opened_by(said):
    """"Open my podcast setup". Only one that there is: "open my Slack workspace" is for the AI."""
    if name := _project_opened_by(said):
        items = _of_project(name)
        return items[0] if len(items) == 1 else None
    if not re.search(_KIND, said):
        return None
    found = re.fullmatch(f"(?:(?:open|launch|start|load|restore|bring up|bring back|pull up|switch to|change to|go to|use|set up)(?: up)? )?{_MY}(.+?) {_KIND}", said)
    return found and find(found[1], everything())


def projects():
    return [note for note in memory.everything() if note.kind == "project"]


def _project_opened_by(said):
    found = said.endswith(" project") and re.fullmatch(f"(?:open|launch|start|load|bring up|switch to|go to)(?: up)? {_MY}(.+?) project", said)
    return found[1] if found else None


def _project(name):
    """The one in the memory that goes by this name."""
    bare = lambda text: re.sub(r"^(the|my|our) ", "", wakeword.words(text))
    return next((note for note in projects() if bare(name) in map(bare, (note.name, *note.also))), None)


def _of_project(name):
    items = [item for item in everything() if item.project]
    if not items:
        return []
    note = _project(name)
    names = {wakeword.words(name), wakeword.words(note.name if note else name)}
    return [item for item in items if wakeword.words(item.project) in names]


def wish(text):
    """("save", name or nothing), ("rename", id, name), ("delete", id), ("back", id), ("add", folder, id), ("drop", folder, id), ("project", its name or nothing, id),
    ("open project", name) for one with no workspace or several, ("list",), ("show",), or None."""
    import teach
    said = quick.plain(wakeword.remainder(text))
    if name := _project_opened_by(said):
        count = len(_of_project(name))
        return ("open project", name) if count > 1 or not count and everything() and (note := _project(name)) and not note.is_private else None
    if not re.search(_KIND, said):
        return None
    if re.fullmatch(f"(?:list|what are|tell me)(?: me)? (?:all )?(?:(?:of )?(?:the|my|your) )?{_KIND}s|(?:what|which) {_KIND}s (?:do i have|have i (?:saved|made)|are there|do you (?:have|know))", said):
        return "list",
    if re.fullmatch(f"(?:show|open)(?: me)? (?:all )?(?:(?:of )?(?:the|my|your) )?{_KIND}s", said):
        return "show",
    verb = "(?:save|keep|store|remember)"
    if re.fullmatch(f"{verb} (?:{_THIS}|this as (?:a|my)(?: new)? {_KIND})", said):
        return "save", ""
    if found := re.fullmatch(f"{verb} {_OPEN} (?:as|under|and call it) {_NEW}(.+?) {_KIND}", said) or re.fullmatch(f"{verb} {_THIS} (?:as|under|and call it|called|named) {_NEW}(.+?)(?: {_KIND})?", said) or re.fullmatch(f"(?:create|make|set up) (?:a|my)(?: new)? {_KIND} (?:called|named) ((?!.*\\b(?:in|on|for|at|with)\\b).+)", said):
        return ("save", _written(found[1], text)) if _is_name(found[1]) else None
    # What follows is about one that there is.
    items = everything()
    # Paths only make sense as they were written.
    if (found := re.fullmatch(r"(add|remove|drop|take) (.+) (?:to|from|out of) (?:(?:the|my|our) )?(.+?) (?:set ?up|work ?space)", teach.plain(text), re.I)) and (item := find(wakeword.words(found[3]), items)) and (folder := _folder_in(found[2])) is not None:
        return "add" if found[1].lower() == "add" else "drop", folder, item.id
    if found := re.fullmatch(f"(?:put|move|add|link) {_MY}(.+?) {_KIND} (?:in|into|to|under|with) {_MY}(.+?) project|{_MY}(.+?) {_KIND} (?:belongs to|is for|is part of) {_MY}(.+?) project", said):
        if item := find(found[1] or found[3], items):
            return "project", found[2] or found[4], item.id
    if (found := re.fullmatch(f"(?:take|remove) {_MY}(.+?) {_KIND} (?:out of|from) (?:its|{_MY}(?:.+?)) project", said)) and (item := find(found[1], items)):
        return "project", "", item.id
    if (found := re.fullmatch(f"(?:update|replace|overwrite) {_MY}(.+?) {_KIND}(?: with (?:{_OPEN}|{_THIS}))?", said)) and (item := find(found[1], items)):
        return "save", item.name
    if (found := re.fullmatch(f"rename {_MY}(.+?) {_KIND} (?:to|as|into) (?:(?:the|my|our|a) )?(.+?)(?: {_KIND})?", said)) and (item := find(found[1], items)) and _is_name(found[2]):
        return "rename", item.id, _written(found[2], text)
    if (found := re.fullmatch(f"(?:delete|remove|forget) {_MY}(.+?) {_KIND}", said)) and (item := find(found[1], items)):
        return "delete", item.id
    if (found := re.fullmatch(f"(?:go back to|bring back|restore|get back) {_MY}(?:old|earlier|previous|last)(?: version of)? {_MY}(.+?) {_KIND}|undo {_MY}(?:last )?changes? to {_MY}(.+?) {_KIND}", said)) and (item := find(found[1] or found[2], items)):
        return "back", item.id
    return None


def _folder_in(words):
    """"the folder ~/a", "my Downloads folder", "~/a": what is left of it. None if it is no folder, and nothing if it isn't said which."""
    found = re.fullmatch(r"(?:(?:the|my|this|a|another) )?(?:(folder)(?: |$))?(.*?)((?:^| )folder)?", words, re.I)
    name = found[2].strip("\"“”'‘’ ")
    return name if found[1] or found[3] or _is_path(name) else None


def _is_path(name):
    return bool(re.match(r"~[\\/]|[A-Za-z]:[\\/]|[\\/]", name))


def _is_name(name):
    words = name.split()
    if len(words) > 6 or {"which", "that", "if", "when", "because", "then", "before", "after"} & set(words) or name in ("new", "current", "old", "next", "last", "other", "this", "same"):
        return False
    return not any(one == "and" and two in wakeword.COMMANDS | wakeword.QUESTIONS for one, two in zip(words, words[1:]))  # "… and open Mail"


def _capital(name):
    return name[:1].upper() + name[1:]


def _written(name, text):
    """The name as it was typed: "iOS work", not "ios work"."""
    words, count = text.split(), len(name.split())
    for i in reversed(range(len(words))):
        for end in range(i + 1, min(len(words), i + count) + 1):
            if wakeword.words(" ".join(words[i:end])) == name:
                return _capital(memory.clean(" ".join(words[i:end]).strip("\"“”'‘’.,!?:;")))
    return _capital(name)


# Answering

def reply(text):
    """None if it is about something else, ("say", words), ("show",), or ("ask", concern, detail, then): then(is_allowed) gives what to say, or None."""
    wanted = wish(text)
    if not wanted:
        return None
    (kind, *given), items = wanted, everything()
    if kind == "show":
        return "show",
    if kind == "list":
        how_many = "one workspace" if len(items) == 1 else f"{len(items)} workspaces"
        return "say", f"You have {how_many}: {listed([item.name for item in items])}." if items else "You have no workspaces yet. Say “save this as my podcast setup”, and I keep which apps are open."
    if kind == "save":
        if not given[0] and not privacy.is_on:
            return "say", "What is it for? Say “save this as my podcast setup”, for example."
        return save(given[0], open_now(), text) if quick.installed() or sys.platform != "win32" else ("say", _LOOKING)
    if kind == "open project":
        names = [item.name for item in _of_project(given[0])]
        if not names:
            return "say", f"No workspace belongs to that project yet. You have {listed([item.name for item in items])}. Say “put my {items[0].name} setup in the {given[0]} project”."
        return "say", f"{len(names)} workspaces belong to it: {listed(names)}. Which one? Say “open my {names[0]} setup”."
    item = next(item for item in items if item.id in given)
    if kind == "add":
        path, problem = folder_at(given[0])
        return "say", (add(path, item, text) or f"“{item.name}” opens the folder “{ntpath.basename(path)}” now, too.") if path else problem
    if kind == "drop":
        last = lambda path: wakeword.words(ntpath.basename(path))
        path = next((one for one in (content(item) or {}).get("folders", ()) if last(one) == last(given[0])), None)
        return "say", (drop(path, item, text) or f"“{item.name}” no longer opens “{ntpath.basename(path)}”.") if path else f"“{item.name}” has no folder “{given[0]}”."
    if kind == "project":
        if not given[0]:
            return "say", put(item, "", text) or f"“{item.name}” belongs to no project now."
        note = _project(given[0])
        if not note:
            return "say", f"I have no project called “{given[0]}” in my memory. Add it there first."
        if note.is_private:
            return "say", "That project is a private note, and a workspace isn't encrypted, so I don't write its name there."
        return "say", put(item, note.name, text) or f"“{item.name}” belongs to “{note.name}” now. Say “open the {note.name} project”."
    if kind == "rename":
        return "say", rename(item, given[1], text) or f"It's called “{given[1]}” now."
    if kind == "back":
        return "say", go_back(item, text) or f"“{item.name}” is as it was before."
    return "ask", f"delete the workspace “{item.name}”", words(item), lambda is_allowed: f"“{item.name}” is gone." if is_allowed and remove(item, text) else None


def save(name, apps, heard):
    if privacy.is_on:
        return "say", "This is a private session, so I can't keep that."
    if not apps:
        return "say", "No other app is open that I could keep."
    names, old = f"opens {listed([app['name'] for app in apps])}", find(name, everything())
    if not old:
        if problem := problem_with(name) or keep(chronos.Item("workspace", name), {"format": 1, "apps": apps}):
            return "say", problem
        activity.add(heard, "Saved a workspace", name, level=2)
        return "say", f"Saved. “{name}” {names}. Say “open my {name} setup” when you need it."

    def then(is_allowed):
        if not is_allowed:
            return activity.add(heard, "Held back: replacing a workspace", old.name, is_held=True, level=2)
        now = next((item for item in everything() if item.id == old.id), None)
        if not now:
            return f"“{old.name}” isn't there any more."
        new = content(now) or {"format": 1, "apps": []}
        new["before"], new["apps"] = new["apps"], apps
        if problem := keep(now, new):
            return problem
        activity.add(heard, "Replaced a workspace", now.name, level=2)
        return f"Saved. “{now.name}” {names} now."
    return "ask", f"replace the workspace “{old.name}”", f"Now it {words(old)}\nThen it {names}\nYou can go back to the version before once.", then


def problem_with(name):
    """Why it can't have this name, or None. The words that open it must be free."""
    import teach
    if not wakeword.words(name):
        return "It needs a name."
    if len(name) > 60:
        return "That name is too long."
    if find(name, everything()):
        return f"You have a workspace called “{name}” already."
    for phrase in (f"open my {name} setup", f"{name} setup"):
        if teach.is_taken(wakeword.words(phrase)) or teach.wish(phrase):
            return f"“{_capital(phrase)}” already means something else. Pick another name."
    return None


def rename(item, name, heard):
    inside, old = content(item), item.name
    if not inside:
        return _UNREADABLE
    if not find(name, [item]) and (problem := problem_with(name)):  # else it is only written differently
        return problem
    item.name = name
    if problem := keep(item, inside):
        return problem
    activity.add(heard, "Renamed a workspace", f"{old} → {name}", level=2)


def _change(item, inside, what, detail, heard):
    if problem := keep(item, inside):
        return problem
    activity.add(heard, what, detail, level=2)


def add(folder, item, heard):
    inside = content(item)
    if not inside:
        return _UNREADABLE
    now = inside.setdefault("folders", [])
    if folder in now:
        return f"“{item.name}” opens that folder already."
    if len(now) >= 10:
        return "Ten folders are the most for one workspace."
    now.append(folder)
    return _change(item, inside, "Added a folder to a workspace", f"{folder} → {item.name}", heard)


def drop(folder, item, heard):
    inside = content(item)
    if not inside:
        return _UNREADABLE
    inside["folders"] = [one for one in inside.get("folders", ()) if one != folder]
    return _change(item, inside, "Took a folder out of a workspace", f"{folder} ← {item.name}", heard)


def put(item, project, heard):
    inside = content(item)
    if not inside:
        return _UNREADABLE
    item.project = project
    return _change(item, inside, "Put a workspace in a project" if project else "Took a workspace out of its project", f"{item.name} → {project}" if project else item.name, heard)


def go_back(item, heard):
    """The two change places, so this can be taken back as well."""
    inside = content(item)
    if not inside:
        return _UNREADABLE
    if inside.get("before") is None:
        return f"I have no earlier version of “{item.name}”."
    inside["apps"], inside["before"] = inside["before"], inside["apps"]
    if problem := keep(item, inside):
        return problem
    activity.add(heard, "Went back to the version before of a workspace", item.name, level=2)


def remove(item, heard):
    if not delete(item):
        return False
    activity.add(heard, "Deleted a workspace", item.name, level=2)
    return True


_LOOKING = "I'm still looking for your apps. Try again in a moment."
_UNREADABLE = "I can't read that workspace. It may come from a newer version of me."


def words(item):
    inside = content(item)
    if not inside:
        return _UNREADABLE
    apps = [app["name"] for app in inside["apps"] if not is_excluded(app)]
    parts = apps + [f"the folder “{ntpath.basename(folder)}”" for folder in inside.get("folders", ())]
    return (f"opens {listed(parts)}" if parts else "opens nothing any more") + (f", for the project “{item.project}”" if item.project else "")


def listed(names):
    names = [*names[:8], f"{len(names) - 8} more"] if len(names) > 9 else names
    return names[0] if len(names) == 1 else f"{', '.join(names[:-1])}{',' if len(names) > 2 else ''} and {names[-1]}"


# Folders

def _is_there(path):
    return os.path.isdir(path)


def folder_at(name):
    """(where a folder is that was named, why it can't be used). Whether it is there is only looked up where skills may move files, too."""
    if not name:
        return None, "Which folder? Tell me its path, such as ~/Projects/podcast, or choose it in the Skills window."
    is_far = re.match(r"[\\/]{2}", name)  # only asking another computer would tell it who asks
    places = [] if is_far else [path for path in map(guard.full, [name] if _is_path(name) else [above + name for above in ("~/", "~/Documents/", "~/Desktop/")]) if _is_ordinary(path)]
    if not places:
        return None, "I leave settings, hidden files and private places alone, so I can't open that folder."
    return next(filter(_is_there, places), None), f"I can't find a folder “{name}”. Tell me its whole path, such as ~/Projects/podcast."


def _is_ordinary(path):
    return guard.is_ordinary(path) and path.rstrip("\\").lower() != guard.HOME.lower()


def usable(folders):
    """(those that can be opened, the names of the others). Looked at again: what is there now may be a link to somewhere else."""
    found, gone = [], []
    for folder in folders:
        full = guard.full(folder)
        if _is_ordinary(full) and _is_there(full):
            found.append(full)
        else:
            gone.append(ntpath.basename(folder))
    return found, gone


# The apps

def is_excluded(app):
    return any(map(privacy.excluded, {app["program"], app["name"], *quick.programs(app["name"])} - {""}))


def app_of(program, title, apps):
    """The app in the Start menu that a program belongs to: (name, id). Nothing else is ever started."""
    program = program.lower()
    if program == "applicationframehost":  # it holds the windows of Windows' own apps, and the title is their name. It isn't kept
        name = wakeword.words(title)
        return (name, apps[name]) if name in apps else None
    ends = lambda id: re.split(r"[\\/]", id.lower())[-1] == f"{program}.exe"
    names = {program.replace(" ", ""), program.split(".")[0]}
    tests = (lambda name, id: ends(id), lambda name, id: name.replace(" ", "") in names, lambda name, id: bool(names & quick.programs(name)))
    for test in tests:
        if found := [(name, id) for name, id in apps.items() if test(name, id)]:
            return min(found, key=lambda one: len(one[0]))
    return None


def open_now():
    """What is open now, the front one first."""
    if sys.platform != "win32":
        return []
    import win
    apps, found, screens = quick.installed(), {}, win.screens()
    for window, process, title, *_ in win.windows(with_minimised=True):
        program = win.program_of(window)
        if process == os.getpid() or not program or not (app := app_of(program, title, apps)):
            continue
        one = {"id": app[1], "name": app[0].title(), "program": program, "places": []}
        if is_excluded(one):
            continue
        one = found.setdefault(app[1], one)
        if len(one["places"]) < places.MOST and win.is_ordinary(window) and not win.is_minimised(window) and (place := places.place_of(*win.box_of(window), screens)):
            one["places"].append(place)
    return list(found.values())


def sorted_out(apps, installed):
    """What can be opened, the names of what can't be found, and whether some are left out because they are excluded."""
    wanted, ids = [app for app in apps if not is_excluded(app)], set(installed.values())
    # An update may have changed the id.
    found = [(app, app["id"] if app["id"] in ids else installed.get(wakeword.words(app["name"]))) for app in wanted]
    return [one for one in found if one[1]], [app["name"] for app, id in found if not id], len(wanted) < len(apps)


def start(item):
    """Opens all of it, the first app in front. Gives what to show, and whether to say it too."""
    inside = content(item)
    if not inside:
        return _UNREADABLE, True
    installed, folders = quick.installed(), inside.get("folders", ())
    if not installed and inside["apps"]:
        return _LOOKING, True
    found, gone, has_excluded = sorted_out(inside["apps"], installed)
    if folders and is_excluded({"id": "", "name": "File Explorer", "program": "explorer"}):
        folders, has_excluded = [], True
    folders, lost = usable(folders)
    gone += lost
    for folder in folders:
        try:
            os.startfile(folder.rstrip("\\") + "\\")  # with this at the end it can't be taken for a program of that name
        except (OSError, AttributeError) as problem:
            log.add("a folder did not open", problem)
            gone.append(ntpath.basename(folder))
    if sys.platform == "win32" and found:
        import win
        there = {}
        for window, _, title, *_ in win.windows(with_minimised=True):
            if app := app_of(win.program_of(window), title, installed):
                there.setdefault(app[1], window)
        places.begin()
        named = lambda program, title: (app_of(program, title, installed) or (None, None))[1]
        places.put({id: app.get("places") or [] for app, id in found}, {id for _, id in found if id not in there}, named)
        for app, id in reversed(found):
            if id in there:  # starting it again would open one more window
                win.raise_window(there[id])
                continue
            try:
                subprocess.Popen(["explorer.exe", f"shell:AppsFolder\\{id}"])
            except OSError as problem:
                log.add("an app did not open", problem)
                gone.append(app["name"])
    return outcome(item.name, bool(found or folders) and len(gone) < len(inside["apps"]) + len(inside.get("folders", ())), gone, has_excluded)


def outcome(name, is_any, gone, has_excluded):
    missing = f"I can't find {listed(gone)} any more" if gone else ""
    if not is_any:
        return (f"{missing}, so “{name}” has nothing to open." if missing else f"Everything in “{name}” is on your list of excluded apps." if has_excluded else f"There is nothing in “{name}”."), True
    return (f"Opening “{name}”. {missing}.", True) if missing else (f"Opening “{name}”", False)


def _pretended():
    return [memory.Note("Radio hour", ["the show"], kind="project"), memory.Note("Garden", kind="project"), memory.Note("Surprise", kind="project", is_private=True)]


def check():
    from pathlib import Path
    from unittest import mock
    import settings, tempfile
    app = lambda name: {"id": f"check.{name.lower()}", "name": name, "program": name.lower()}
    with (tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as place, mock.patch.object(settings, "folder", Path(place)), mock.patch.object(activity, "is_checking", True), mock.patch.object(chronos, "on_change", lambda: None),
          mock.patch(f"{__name__}.on_change", lambda: None), mock.patch(f"{__name__}.projects", _pretended), mock.patch.object(guard, "HOME", r"C:\Users\me"),
          mock.patch.dict(settings._values, excludedApps=[])):
        try:
            # Saving, replacing after an OK, and going back once.
            assert "opens Notepad and Mail" in save("Studio", [app("Notepad"), app("Mail")], "")[1] and save("Empty", [], "")[1].startswith("No other app")
            now = lambda: content(find("studio", everything()))
            kind, _, detail, then = save("studio", [app("Edge")], "")
            assert kind == "ask" and "Notepad and Mail" in detail and then(False) is None and len(now()["apps"]) == 2
            assert "Edge" in then(True) and now()["apps"] == [app("Edge")] and len(now()["before"]) == 2
            assert reply("go back to the old studio setup")[0] == "say" and len(now()["apps"]) == 2 and now()["before"] == [app("Edge")]
            keep(chronos.Item("workspace", "Podcast"), {"format": 1, "apps": [app("Notepad")]})

            # Projects of the memory, and folders.
            say = lambda text: reply(text)[1]
            assert "“Radio hour”" in say("put my podcast setup in the show project") and find("podcast", everything()).project == "Radio hour"
            assert "private" in say("put my podcast setup in the surprise project") and "no project" in say("put my podcast setup in the moon project") and "No workspace belongs" in say("open the garden project")
            podcast = guard.full("~/Documents/Podcast")
            with mock.patch(f"{__name__}._is_there", lambda path: path.endswith("\\Documents\\Podcast") or path.startswith((guard.full("~/AppData"), guard.full("~/.ssh"), "C:\\Windows", "\\\\"))):
                assert folder_at("Podcast")[0] == podcast == folder_at("~/Documents/Podcast")[0] and not folder_at("Nothing")[0]
                for bad in ("~/AppData/Roaming", "~/.ssh", "C:/Windows", "~/Documents/../AppData/Local", "~/", "C:\\", "AppData/Roaming", "\\\\server\\share", "//server/share"):
                    assert not folder_at(bad)[0], bad
                assert usable([podcast, guard.full("~/AppData/Roaming")]) == ([podcast], ["Roaming"])
            assert usable([podcast + " that isn't there"]) == ([], ["Podcast that isn't there"])
            studio = lambda: find("studio", everything())
            assert add(podcast, studio(), "") is None and add(podcast, studio(), "") and now()["folders"] == [podcast] and "the folder “Podcast”" in words(studio())
            assert "no longer" in say("remove the podcast folder from my studio setup") and now()["folders"] == []
            assert "already" in reply("rename my studio setup to podcast")[1] and "“Radio”" in reply("rename my studio setup to Radio")[1] and find("radio", everything())
            gone = reply("delete my radio setup")[3]
            assert gone(False) is None and find("radio", everything()) and gone(True) and not find("radio", everything())
            with mock.patch.object(privacy, "is_on", True):
                assert "private" in save("Secret", [app("Notepad")], "")[1] and not find("secret", everything())
            assert content(chronos.Item("workspace", "x", '{"format": 2, "apps": []}')) is None and content(chronos.Item("workspace", "x", "[]")) is None

            # What may be opened: only what the Start menu has.
            apps = {"notepad": "Microsoft.WindowsNotepad_8wekyb3d8bbwe!App", "google chrome": "Chrome", "word": r"{6D80}\Microsoft Office\root\Office16\WINWORD.EXE", "calculator": "Calc!App", "whatsapp": "WA!App", "file explorer": "Microsoft.Windows.Explorer"}
            for program, title, name in (("Notepad", "secret.txt", "notepad"), ("chrome", "", "google chrome"), ("WINWORD", "", "word"), ("ApplicationFrameHost", "Calculator", "calculator"), ("ApplicationFrameHost", "x", None), ("WhatsApp.Root", "", "whatsapp"),
                                         ("explorer", "", "file explorer"), ("malware", "", None)):
                assert (app_of(program, title, apps) or (None,))[0] == name, program
            there, gone, _ = sorted_out([app("Notepad"), app("B"), {**app("Chrome"), "id": "Chrome"}], apps)
            assert [id for _, id in there] == ["Microsoft.WindowsNotepad_8wekyb3d8bbwe!App", "Chrome"] and gone == ["B"]
            assert outcome("X", True, ["B", "C"], False) == ("Opening “X”. I can't find B and C any more.", True) and not outcome("X", True, [], True)[1] and "excluded" in outcome("X", False, [], True)[0]
            settings._values["excludedApps"] = ["chrome", "WINWORD"]
            assert is_excluded(app("Chrome")) and is_excluded({"id": "", "name": "Google Chrome", "program": ""}) and is_excluded({"id": "", "name": "Word", "program": "WINWORD"}) and not is_excluded(app("Notepad"))
            assert sorted_out([app("Chrome")], apps) == ([], [], True) and all(not is_excluded(one) for one in open_now())
        finally:
            chronos.close()


def check_shared(file):
    """Which sentences mean what."""
    from pathlib import Path
    from unittest import mock
    import settings, tempfile, forge, teach
    cases = json.loads(file.read_text("utf-8"))["workspaces"]
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as place, mock.patch.object(settings, "folder", Path(place)), mock.patch.object(chronos, "on_change", lambda: None), mock.patch(f"{__name__}.on_change", lambda: None), mock.patch(f"{__name__}.projects", _pretended):
        try:
            for name in cases["names"]:
                assert keep(chronos.Item("workspace", name, project=cases["projects"].get(name, "")), {"format": 1, "apps": [{"id": "a", "name": "a", "program": "a"}]}) is None
            ids = {item.id: item.name for item in everything()}

            def told(text):
                if commands := quick.commands_in(text):
                    return [f"open {given[0].name}" if kind == "workspace" else "other" for kind, *given in commands]
                return [ids.get(part, part) for part in wish(text) or ()]
            for text, *wanted in cases["said"]:
                assert told(text) == wanted, (text, told(text))
            for text in cases["none"]:
                assert not told(text) and not forge.knows(text), (text, told(text))
            assert forge.knows("open my podcast setup") and teach.problem("open my podcast setup") and teach.problem("save this as my studio setup")
        finally:
            chronos.close()
    print("workspaces passed")

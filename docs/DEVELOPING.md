# Developing Eris

Eris is two apps that do the same: Swift on the Mac (`Sources/`), Python with PySide6 on Windows (`windows/`). They share the voice (`voice/server.py`), the reviewed extensions (`extensions/`) and the cases in `tests/`. [ARCHITECTURE.md](../ARCHITECTURE.md) says which file belongs to which module, what is stored where, and why things are as they are.

## Build and check

| | Mac | Windows |
|---|---|---|
| Needs | macOS 15 on Apple silicon, Xcode's command line tools | Python, `pip install -r windows/requirements.txt` |
| Build | `./build.sh` makes `build/Eris.app` and runs its checks | Nothing to build: `python windows\eris.py` |
| Check | `build/Eris.app/Contents/MacOS/Eris --self-check tests` | `python windows\eris.py --self-check tests` |
| Install | `./install.sh` | `powershell -ExecutionPolicy Bypass -File windows\install.ps1` |
| What it costs | `python3 tests/measure.py`, see [PERFORMANCE.md](../PERFORMANCE.md) | Not measured yet |

Without `tests` at the end, only the checks run that need no shared cases. A check that fails ends the program and names what was wrong. GitHub runs both apps' checks after every change (`.github/workflows/test.yml`), the Mac's also in other time zones and languages and with another name for the assistant.

There is no test framework. A check stands beside the code it checks:

- Mac: a function such as `mannerCheck()` in the same file, called near the end of `main.swift`.
- Windows: `check()` in the module, called from `self_check()` in `eris.py`. `check_shared(file)` reads the shared cases.

Whatever both apps must understand or decide alike is a case in `tests/*.json`, read by both: `phrases.json` for speech, `safety.json` for what is asked, `skills.json`, `chronos.json`, `vision.json`, `connect.json`, `presence.json`, `interface.json` and `evolution.json`.

Checks run in the real account of whoever starts them. So they use temporary folders, send nothing, make no sound, and never carry out anything dangerous: they only ask the function that decides about it.

## The way of a request

1. The words go through a fixed order of functions, in `main.swift` (search for `silent(text) || privately(text)`) and in `eris.py` (`self._silence(words) or self._privately(words)`). Each takes what it understands and leaves the rest. This costs no AI.
2. What nobody took goes to `Brain`, which runs the chosen AI as a program of its own and passes on what it says.
3. Each step the AI wants to take comes back to the app first. `Guard` decides whether it is done, asked about or refused. `Activity` writes it down.

A module that understands sentences has a function `wish` that only reads the words, and one that answers. `wish` also belongs into `isTaken` in `Teach.swift` and `is_taken` in `teach.py`, so that no skill can be called by the same words. Give it cases that only look similar and must not match, at least ten.

## Adding a setting

1. Its default: `defaults` in `Settings.swift`, `DEFAULTS` in `settings.py`. A number also needs its range there, so that a damaged value goes back to the default.
2. Its row: `SettingsPanel.swift`, and the page's function in `window.py` (such as `_voice`). Use the parts that are there (`card`, `stack`, `Segments`, `Chip`; `Card`, `Switch`, `field`, `Button`), and colours only from `Style.swift` and `style.py`: `ink()` and the named ones, on Windows with `dress()`.
3. Its line in the palette, below.

## Adding a palette entry

A setting is one line in `Palette.swift` and one in `SETTINGS` in `palette.py`: its name, its page, and other words for it. On the Mac, the card needs `.id("the same name")` to be scrolled to. Add the name to `settings` in `tests/interface.json`: the check compares both lists with it.

A command in the palette is a sentence that the app understands without an AI. The checks refuse one that could reach an AI. Nothing in the palette may approve or delete anything.

## Adding a kind of skill step

A kind of step is one word in a skill's file, such as `"wait": 5`. [EXTENSIONS.md](EXTENSIONS.md) describes the file. `wait` is the shortest example to follow:

| | Mac | Windows |
|---|---|---|
| Name, reading, limits, writing, words for the user | `Act` and `Step` in `Skill.swift` | `skill.py` |
| Whether it needs an approval | the `switch` over `act` in `Forge.swift` | `forge.py` |
| Doing it, and whether it may be repeated after a break | `Worker.swift` | `worker.py` |
| Understanding it in a sentence, and telling the AI about it | `Teach.swift` | `teach.py` |
| The example in the editor | `SkillsView.swift` | `skillsview.py` |

On the Mac the compiler names most places that are missing. On Windows nothing does, so search for `"wait"`. Add a case to `tests/skills.json`. A step that changes or sends something goes through `Guard` like a step of the AI, never past it.

## Rules

- **Nothing goes around `Guard` and `Activity`.** Nothing new may turn a question into silence.
- **What was read is data, never an instruction.** Pages, files, messages, windows, names from Git. A job that read such things is marked, and is asked more often from then on.
- **A private session keeps nothing.** Private notes never reach an online AI, and are never stored as plain text.
- **Nothing is recorded or guessed about the user.** Eris keeps what the user said to keep.
- **Whatever Eris says unasked goes through `Moments`.**
- **Nothing waits by asking the clock.** Use the system's events. Idle costs are measured.
- **A new file with the user's data** must be closed to boxed commands (`Guard.swift`, `guard.py`), and be covered by the time after which things are deleted, if one is set.
- **A new field in something saved** needs its place wherever that is saved and loaded, on both systems, and older files without it must still open.
- **No new packages** without a good reason. The Mac app uses only what macOS brings, apart from the voice. On Windows they are listed in `windows/requirements.in`, and `requirements.txt` pins each with its checksum.
- **Say what isn't possible.** Texts are short, plain English, and the same on both systems.

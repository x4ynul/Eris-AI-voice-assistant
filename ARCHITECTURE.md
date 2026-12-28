# Architecture

How Eris is built today (1.2.3). What is planned is in [ROADMAP.md](ROADMAP.md).

## Processes

Eris is one small native app that starts helpers only when it needs them.

| Process | Runs | Lives |
|---|---|---|
| Eris | Swift app on the Mac, Python and PySide6 app on Windows | Always |
| AI agent | `claude`, or `codex` for ChatGPT and local models | Starts when the user begins to talk. Closed after 15 quiet minutes, two in Eco mode |
| Voice | [server.py](voice/server.py) with Kokoro, shared by both versions | Starts when it is first needed. Closed after ten quiet minutes, one in Eco mode, never in Performance mode |
| Speech recognition | macOS itself; Whisper inside the app on Windows | On demand, or while the wake word is on. Whisper leaves like the voice |

There is no server, no database and no account of our own. Eris talks to GitHub to look for updates; everything else goes through the chosen AI agent.

## One request

1. [HoldKey](Sources/HoldKey.swift), the wake word in [Listener](Sources/Listener.swift) or the text box starts it. The agent and the voice load while the user is still talking.
2. [main.swift](Sources/main.swift) first tries what needs no AI: silent mode, stopping, answering a question of consent, then [Quick](Sources/Quick.swift) for everyday commands.
3. Otherwise [Brain](Sources/Brain.swift) adds the notes that fit from [Memory](Sources/Memory.swift) and sends the request to the agent through [Provider](Sources/Provider.swift).
4. Before the agent acts, it asks the app. [Guard](Sources/Guard.swift) answers: go ahead, run it in a box that macOS enforces, or wait for the user. Every action lands in [Activity](Sources/Activity.swift).
5. The reply streams back. [Speaker](Sources/Speaker.swift) says each sentence as soon as it is complete.

## The planned modules, and where they are now

The specification names nine modules. They are logical parts of one app, not services.

| Module | Today, on the Mac | On Windows |
|---|---|---|
| Core | `main.swift`, `Settings`, `Quick`, `Updates`, `Log`, `Checks` | `eris.py`, `settings.py`, `quick.py`, `updates.py`, `files.py`, `log.py`, `win.py` |
| Brain | `Memory`, `MemoryView`, `Talks` | `memory.py`, `memorymap.py`, `talks.py` |
| Nexus | `Brain`, `Provider`, `Usage` (and `Codex` for ChatGPT and local models) | `brain.py`, `provider.py`, `usage.py` (and `codex.py`) |
| Forge | Background jobs and timers only | The same |
| Sentinel | `Guard`, `Permission`, `Privacy`, `Activity` | `guard.py`, `box.py`, `permissions.py`, `privacy.py`, `activity.py` |
| Chronos | `Talks` and undo in `Activity` | The same |
| Vision | `Look` | `look.py` |
| Connect | `Diary` (calendar and email, read only) | `diary.py` (Outlook) |
| Voice | `Listener`, `Speaker`, `HoldKey`, `StopKey`, `Silent` | `listener.py`, `wakeword.py`, `speaker.py`, `audio.py`, `holdkey.py`, `silent.py` |
| Interface | `CommandCentre`, `Orb*`, `Onboarding`, `SettingsPanel`, `Style`, `FlowingText` | `window.py`, `orb*.py`, `panels.py`, `style.py` |

Careful with names: the file `Brain` runs the AI, so it belongs to Nexus. The module Brain is the memory.

## What is stored

| What | Mac | Windows |
|---|---|---|
| Settings | `UserDefaults`, `app.eris.assistant` | `%LOCALAPPDATA%\Eris\settings.json` |
| Memory, as Markdown | `~/Eris/memory` | `Eris\memory` in the home folder |
| Conversations (200), activity (300), usage (7 days), log (400 KB) | `~/Library/Application Support/Eris` | `%LOCALAPPDATA%\Eris` |
| What edited files and notes held before, for undo (100 MB) | `~/Library/Application Support/Eris/undo` | `%LOCALAPPDATA%\Eris\undo` |
| Work and reports | `~/Eris/workspace`, `~/Eris/reports` | The same |

All of it is plain text that only the user's account can reach. None of it is encrypted by Eris.

## Differences between the platforms

- **Two code bases.** The Mac app is Swift, the Windows app is Python. They share the voice and [phrases.json](tests/phrases.json), which holds both to the same understanding of speech. The safety rules are written twice as well, and [safety.json](tests/safety.json) holds both to the same answers.
- **The box.** macOS confines commands with `sandbox-exec`, Windows with an AppContainer ([box.py](windows/box.py)). Both are tried when the app opens; where they do not hold, commands wait for the user. The one on Windows is used only before anything of the user's or from the web was read.
- **Speech.** macOS recognises speech itself. Windows runs Whisper.

## Decisions

1. **Two native apps, no Electron.** Smaller and quieter when idle. The price is that features are written twice, Mac first.
2. **The AI is a command-line agent, not an API key.** People use the plan they already have, and Eris never holds a credential.
3. **The app decides, not the AI.** Rules in a prompt can be talked away. `Guard` is code.
4. **The voice is a process of its own.** It can be dropped to free its memory, a crash does not take the app along, and its GPL part (espeak-ng) stays apart from our MIT code.
5. **The self-check is part of the app.** `--self-check` runs on the user's own Mac before an update is installed, and needs no Xcode. It lives in `Checks` and `SafetyCheck`, or in each file on Windows.
6. **Memory stays in Markdown until the database is ready** (phase 2). Users can read and edit it, so the database has to import it without loss.
7. **Load on first use** (phase 0). The voice no longer starts with the app. Whoever talks waits no longer than before, because it loads while they speak.
8. **The log takes only texts written in the program** (phase 0). Filtering secrets out of free text always misses one. So on the Mac the compiler refuses anything else (`StaticString`), and on Windows the self-check reads the code and refuses it. The price is less detail in bug reports.
9. **A mode is a set of limits, not a second way of working** (phase 0). `Guard` does not know the modes, and the safety cases run in all three.
10. **A permission is narrow, and only the user's hand gives it** (phase 1). It covers one folder or one site, never a kind of command. Nothing the AI runs may hold the key or press the button.

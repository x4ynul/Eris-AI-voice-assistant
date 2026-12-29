# Roadmap

Eris grows from a voice assistant into a personal intelligence layer: it remembers, learns, adapts and acts, and it belongs to its user. The full plan is in [SPECIFICATION.md](docs/SPECIFICATION.md); this page is the order of work. What exists today is in [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md).

One phase at a time, in small steps: Mac first, then Windows. Each phase ends with a test by someone who does not know the code, and a release.

| Phase | Name | Release | Needs |
|---|---|---|---|
| 0 | Lite: foundations, measuring, load on demand | 1.2.x | |
| 1 | Sentinel: one safety system for every AI | 1.3 | 0 |
| 2 | Brain: a private memory that lasts | 1.4 | 1, for private and encrypted notes |
| 3 | Nexus: any AI, one Eris | 1.5 | 1, 2 |
| 4 | Forge: skills she learns from you | 1.6 | 1, 2 |
| 5 | Chronos: picks up where you left off | 1.7 | 2, 4 |
| 6 | Vision: understands and uses the screen | 1.8 | 1 |
| 7 | Connect: tools and services from outside | 1.9 | 1, 4 |
| 8 | Presence: voice and timing | 1.10 | 2, 7 |
| 9 | Interface: a home for all of it | 1.11 | The parts it shows |
| 10 | Evolution: across devices | 2.0 | All |

The specification gives phase 1 the number 1.2. That number was already released, so every later one moves up by one. 2.0 stays.

## Phase 0, step by step

- [x] Audit, architecture, status, baseline
- [x] The voice loads on first use (Mac)
- [x] A script that measures against budgets, run by GitHub
- [x] The same on Windows, where Whisper now also leaves when it is not used
- [x] Move the self-check out of `main.swift`
- [x] One list of safety cases that both versions have to pass ([safety.json](tests/safety.json))
- [x] Say so when a note or conversation could not be saved (Mac)
- [x] A log file that never holds secrets or requests
- [x] Eco, Balanced and Performance modes

## Phase 1, step by step

- [x] Files that were read can't leave in an address, by typing or in a page Eris made (tasks 4, 7, 8, 25)
- [x] ChatGPT and local models on Windows obey the same rules as Claude (1, 3)
- [x] Installing and updating: checksum, locked packages, swap in one step, way back (26, 29, 30)
- [ ] Alerts for packages with known holes (27): GitHub's own, which the owner has to switch on
- [x] Each action has a level, and permissions can last, end and be taken back (2, 6, 10, 11)
- [x] Private session, excluded apps, how long things are kept, what is hidden in Activity (16, 21 to 24)
- [x] A key for the kill switch; undo that survives a restart (12, 19)
- [x] The box: turned round on the Mac, so that nothing is allowed unless listed, and one for Windows (5). The one for Windows holds on GitHub's servers since 1.2.4

Signed releases (28) need the owner's paid Apple account. Encrypted storage (20) comes with the database of phase 2.

## Outside projects

Looked up on 28 December 2026. The rule stays: verify again and build a prototype before anything is added. So far Eris needs none of them.

| Project | Licence | What it means for Eris (MIT) |
|---|---|---|
| GRDB.swift, sqlite-vec, FluidAudio, KeyboardShortcuts, LaunchAtLogin, SQLCipher | MIT, Apache 2.0 or BSD | May be used. macOS already does what LaunchAtLogin does, and Eris uses that |
| Sparkle, MCP Swift SDK, MCP Servers, LiteLLM | GitHub does not recognise one licence | Read the licence files before use |
| Ice | GPL 3.0 | Ideas only, no code |
| ScreenHand | AGPL 3.0 | Ideas only, no code |
| Screenpipe | Commercial | Ideas only, no code |
| Anthropic Skills | None for the whole repository | Check each skill |
| Hammerspoon | MIT, but archived | Reference only, no longer maintained |
| The others in the specification | MIT, Apache 2.0, BSD or MPL 2.0 | References |

## Phase 2, step by step

The numbers are the tasks in the specification.

- [x] A database: the old notes move in without loss and stay as a backup (1, 2, 4)
- [x] Where a note came from, how sure it is, and an OK for notes that a page or file prompted (13, 14)
- [x] Private notes: marked, encrypted, and never sent to an online AI without an OK (25 to 27)
- [x] Search in what notes say, and send only the best few (18, 20, 23)
- [x] Kinds of memory: facts, preferences, projects, how-tos, events (3, 5 to 10)
- [x] Tidying: duplicates, contradictions, fading, never deleting (15 to 17, 19)
- [x] Search by meaning, if it clearly beats searching words (21, 22, 24): measured, and it doesn't, so it is not built ([decision 13](ARCHITECTURE.md#decisions))
- [x] The memory window: see, correct and delete everything (11, 12, 28, 30, 32)
- [x] Take it with you: export and import (29, 31)
- [x] The release

## Phase 3, step by step

- [x] One common form for every AI, with what each can do (1 to 5, 8, 16)
- [x] Notice problems early, and say what to do about them (17, 18)
- [x] Switch the AI without losing the thread (7)
- [x] A backup AI, with an OK (10)
- [x] The right model for each request, and private things on this computer (9, 11, 12, 25)
- [x] Fewer tokens: summaries, limits, a leaner start (13 to 15)
- [x] A service of the user's own (6, 21)
- [x] Use, cost and a comparison (19, 20, 22)
- [x] Specialists (23). Several AIs together (24): only one asked by name, see [decision 21](ARCHITECTURE.md#decisions)
- [x] The release

## Phase 4, step by step

- [x] A safe base: a fixed form for skills, a runner, the same rules as everywhere, time limits, the stop key (2, 8, 9, 10, 20, 29)
- [x] Teach it by talking: describe, see the steps, approve, run by name (1)
- [x] "Remember how you did that", from the list of what she did; the screen is never recorded (14)
- [x] The skills window: see, change, delete, try without doing, earlier versions (3 to 5, 7)
- [x] Smarter skills: only if, for each, a skill in a skill, ask first (11 to 13, 30)
- [x] Work that survives a restart: go on, try again a few times, check, report (16, 24 to 28)
- [x] Schedules, and timers that survive a restart (22)
- [x] When something happens: a file lands, an app opens or quits (23)
- [x] Big tasks in parts, in the right order, the most important first (17 to 19, 21)
- [x] Export and import: a stranger's skill does nothing before its steps were seen and approved (6)
- [x] Suggestions, which can be switched off (15)
- [x] Added on the way: allow controlling one app or one exact command for longer, and see all of that in the memory map
- [x] The release

## Phase 5, step by step

- [x] Workspaces: keep which apps belong together, and open them again; storage limits from the start (1 to 3, 19, 20)
- [x] Windows return to their place, where the app allows it (4)
- [x] A workspace can belong to a project and open its folders (5)
- [x] The timeline of a project or a day (6, 9, 16)
- [x] Decisions and bookmarks (7, 8)
- [x] Git history, read only, and earlier versions of a file if they really exist (10, 11)
- [x] "Where were we?" (15)
- [x] Undo everything from one request (17, 18)
- [x] Summaries of a day or a week, also on a schedule, and reminders of dates (12 to 14)
- [x] The release

## Phase 6, step by step

- [x] The window in front as names and texts, before a picture (1 to 5, 20, 21)
- [x] Press, type, choose and scroll, each after an OK (6)
- [x] Selected text and the clipboard, only when asked (10, 11)
- [x] Text in pictures, errors, and "show me where" (8, 9, 18)
- [x] An index of folders you choose, and finding files by what they say (12, 13)
- [x] Reading, summing up and comparing documents (14 to 17)
- [x] The release

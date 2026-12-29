# Development status

As of 29 December 2026, 1.12.1. From reading the code; the numbers are those of the tasks in the [specification](docs/SPECIFICATION.md).

**Implemented** works and is checked. **Partial** exists but does less than asked. **Verify** is there but untested. **Refactor** works and needs reshaping. **Missing** and **Deferred** (on purpose) speak for themselves. "Mac" or "Windows" means only there. Size: S under a day, M days, L weeks.

## What needs attention first

| # | Finding | Where | Plan |
|---|---|---|---|
| 1 | ChatGPT and local models were not held to the app's safety rules | `Codex`, `codex.py` | Fixed on the Mac in 1.2.2, on Windows after 1.2.2. Not yet tried on a Windows PC |
| 2 | Only calendar and email counted as private. After reading a page or a file, Eris could read an ordinary file and open a web address with its contents without asking | `Guard`, `guard.py` | Fixed in 1.2.3 |
| 3 | An update is not checked against a signature. The install command trusts GitHub, and the packages for the voice are pinned only at the top level | `install.sh`, `install.ps1` | Fixed in 1.2.3 as far as checksums go. A signature (task 28) needs the owner's paid Apple account |
| 4 | The safety rules exist twice, in Swift and Python | `Guard`, `guard.py` | Held together by `tests/safety.json`. Every new rule needs a case there |
| 5 | A note or conversation that could not be saved was lost without a word, and a rename that failed could lose the old note | `Memory`, `Talks`; `memory.py`, `talks.py` | Fixed in 1.2.3 |
| 6 | Windows has never been used on a personal PC | `windows/` | Needs a tester |
| 7 | GitHub's Mac machines have been unavailable, so the Mac is checked only on the developer's own | `test.yml` | Check again at each push |
| 8 | The box relies on `sandbox-exec`, which Apple calls deprecated. It works on macOS 26 | `Guard.box` | Kept after a comparison: Apple's App Sandbox lets commands open apps and start jobs, and breaks git, compilers and local servers. Now nothing is allowed unless listed, and if the box ever stops holding, its commands wait for the user (`Guard.boxHolds`) |
| 9 | Until 1.2.1, the Mac's rules could be got round: a file named like a harmless command, links, short paths, moving files into Eris's own folder, and reading keys, browser data or the whole home folder | `Guard` | Fixed in 1.2.2 |
| 10 | Mac, 1.1.0 to 1.2.2: an `osascript` command over several lines could carry any shell command past the approval and the box | `Guard.hereScript` | Fixed in 1.2.3 |
| 11 | Windows, up to 1.2.2: text right after a closing quote, `-Name:value` with `Remove-Item` and a redirection at the start of a line could hide what a command really does | `guard.py` | Fixed in 1.2.3 |
| 12 | On the Mac, ChatGPT and local models may take two steps at once, so one could change what the other was judged by. Windows takes them one at a time | `Link` in `Brain.swift` | Fixed in 1.5.0 |
| 13 | Mac, up to 1.2.2: a command in the box could still press keys and buttons in other apps, because it has Eris's Accessibility permission. It could also hold ⌥, or press “Allow”, and so answer Eris's own question | `Guard.box`, `HoldKey`, `CommandCentre` | Fixed in 1.2.3 |
| 14 | Mac, up to 1.2.2: an AppleScript with two spaces, with a quote inside a comment or a name, or in a JavaScript file could run any shell command past the approval and the box. So could a shell command with an accent on a quote or a line end of Windows. Other apps could also open or write files for a script | `Guard.hidesSigns`, `Guard.script` | Fixed in 1.2.3 |
| 15 | Mac, up to 1.2.2: with a letter that the disk takes for another ("ſ" for "s"), places with passwords and keys could be read without asking | `Guard.isSecret` | Fixed in 1.2.3 |
| 16 | On the Mac, a script for other apps is free unless it holds something known to be risky. Such a list is never complete | `Guard.script` | Turned round in 1.2.3: free only if every word is known, and keys, buttons and addresses stand there as plain text. Up to 1.2.2 a script could send private data in an address or open Terminal through Spotlight. |
| 17 | Mac, up to 1.2.2: a script that `osascript` gets from another command (`echo … \| osascript`) could run any shell command past the approval and the box | `Guard.verdict` | Fixed in 1.2.3 |
| 18 | Windows, up to 1.2.2: after stepping into a folder (`cd ~\AppData\Local; gc Eris\conversations\x`), private places could be read by a relative path without asking | `guard.command` | Fixed in 1.2.3 |
| 19 | Mac: the self-check failed as soon as Eris's workspace held an older file, even a `.DS_Store` from Finder, and the installer then refused | `leakCheck` | Fixed before any release |
| 20 | Mac, up to 1.2.2: commands in the box could read hidden folders where other tools keep keys, such as `~/.gemini`, and most of `~/Library` | `Guard.box` | Fixed in 1.2.3 |
| 21 | Windows, 1.2.3: once it had been opened, the same version could not be installed again, because the self-check found the date of the last start | `privacy.check` | Fixed in 1.2.4 |
| 22 | Windows, 1.2.3: the box never held, because PowerShell found no disk in it. Commands waited for the user instead | `box.py` | Fixed in 1.2.4 |

## Phase 0: Lite

| # | Feature | Status | Files | Change needed | Priority | Depends on | Size | Security | Performance | Done when |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | Audit | Implemented | This page | Repeat per phase | High | | S | Finds gaps | | All files read |
| 2 | Architecture described | Implemented | `ARCHITECTURE.md` | Keep current | High | 1 | S | | | A newcomer finds their way |
| 3 | Module boundaries | Partial | `Checks`; `main.swift`, `eris.py` | Split only where a phase needs it | Medium | 2 | M | Sentinel becomes easier to review | | App and checks are apart |
| 4 | Unneeded dependencies | Implemented | `install.sh`, `requirements.txt` | None on the Mac app; Windows has four direct ones, all used | Low | | S | Less to trust | Small app | Each has a reason |
| 5 | Measure use | Partial: Mac | `tests/measure.py` | Windows, battery, opening time | High | | S | | Shows it | In `PERFORMANCE.md` |
| 6 | Regression budgets | Implemented: Mac | `tests/measure.py`, `test.yml` | Memory of the app in GitHub's run | High | 5 | S | | Stops creep | A breach fails the build |
| 7 | Load on demand | Implemented; verify on a Windows PC | `Speaker`, `Brain`; `speaker.py`, `listener.py` | Measure it on Windows | High | 5 | M | | About 500 MB at start | Nothing heavy runs before use |
| 8 | Module lifecycle | Implemented | `Brain`, `Speaker`, `Listener` | Each starts and closes itself, as the mode says. The modes needed no common form | Low | 7 | M | | Frees memory | Unused parts are closed |
| 9 | Bounded work | Implemented | `Mode`, `settings.MODES`: 1, 4 or 6 requests at most | | Medium | 15 | S | Limits damage | Caps load | Limit is tested |
| 10 | Event driven | Partial | `HoldKey`, `holdkey.py` | The key is asked 12 times a second, which needs no permission; events would need one | Low | | S | Fewer permissions as it is | 0.3% in all | Stays under 1% |
| 11 | One configuration | Implemented | `Settings`, `settings.py` | | Low | | | Damaged values reset | | |
| 12 | Error handling | Implemented | `Diagnostics`, `Memory`, `Talks` | A failed deletion of a conversation is still silent. If an AI removes a note before it writes the new one and that fails, the old one can be taken back under Activity | High | | S | No silent loss | | A full disk is announced |
| 13 | Structured log, redacted | Implemented | `Log`, `log.py` | | Medium | 12 | M | Must not leak | Bounded size | Test finds no secret in it |
| 14 | Resource monitoring | Implemented | `Diagnostics.resources`, `Overview` | None | Medium | 5 | S | | Shows it | In diagnostics |
| 15 | Performance modes | Implemented; battery not measured | `Settings`, `Brain`, `Speaker`, `Orb` | Limits the user can set one by one, if anyone asks for them | Medium | 7, 9 | M | Never loosens rules | The point of it | Safety cases pass in each |
| 16 | Test architecture | Implemented | `--self-check`, `phrases.json`, `safety.json` | A case for every new rule | High | | M | Same rules on both | | One list, two versions |
| 17 | GitHub checks | Verify | `test.yml` | A Mac machine has to turn up | High | | S | | | Both green |
| 18 | Decisions written down | Implemented | `ARCHITECTURE.md` | Add as they are made | Low | 2 | S | | | |

## Phase 1: Sentinel

| # | Feature | Status | Files | Change needed | Priority | Depends on | Size | Security | Performance | Done when |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | One permission engine | Implemented; verify on a Windows PC | `Guard`, `Codex`; `guard.py`, `codex.py` | None | Highest | | L | The core of it | Milliseconds | All pass the same cases |
| 2 | Permissions by capability | Implemented | `Guard.level`, `guard.level` | The level is shown with each question and in Activity, and decides what may last | High | 1 | M | Clearer limits | | Each action has a level |
| 3 | Structured tools | Partial | `Provider`, `Diary` | Named tools instead of shell for common work | Medium | 2 | L | Less to interpret | Fewer tokens | Common tasks need no shell |
| 4 | File restrictions | Partial | `Guard.readsFiles`, `guard.reads_files` | Folders the user approves | Highest | 1 | M | Closes finding 2 | | Reading then sending asks |
| 5 | Isolation | Implemented; verify on a Windows PC | `Guard.box`, `Guard.boxHolds`; `box.py` | On Windows it holds since 1.2.4 on GitHub's servers, which test it after every change; an ordinary PC is still to be tried. Git, moving and deleting files, and programs installed for one user don't work in it. If Apple removes `sandbox-exec`, a new box is needed; until then its commands would wait for the user | High | | L | Strongest barrier | Small | Escape attempts fail |
| 6 | Least privilege | Partial | `Guard` | Follows from 2 and 4 | High | 2, 4 | M | | | |
| 7 | Network control | Implemented for files | `Guard.leak`, `guard._leak`: allowed site by site, for one conversation | Site by site after calendar and email too, instead of every page | High | 4 | M | Stops leaks | | Unknown site asks |
| 8 | Prompt injection | Partial | `Brain` marks web, file and private reading | Web reading is forgotten with the next request. ChatGPT's own web search runs without asking the app | Highest | 4 | M | | | Attack list is held |
| 9 | Confirmation | Implemented | `Approval`, `guard.py` | | | | | By key, not by voice | | |
| 10 | Lasting permissions | Implemented | `Grants`, `permissions.py` | For a folder or a site: this conversation, 24 hours, or until taken back | Medium | 2 | M | Must stay narrow | Fewer questions | Expires as set |
| 11 | Revoking | Implemented | Settings, AI page | | Medium | 10 | S | | | Takes effect at once |
| 12 | Kill switch | Implemented; verify on a Windows PC | `StopKey`, `stopEverything`, `Hands.endStrays`, `codex.end` | On Windows, a command that outlives the program that started it goes on. A job object would end it, but also apps the user has open | High | | S | | | Everything ends in a second |
| 13 | Cancelling | Implemented | `Halt`, `Brain.cancel` | | | | | | | |
| 14 | Timeouts | Implemented | `Brain`: 15 min without a sign; questions 10 min | | | | | | | |
| 15 | Credentials | Implemented | Agents sign in themselves. The key of the user's own service is in the keychain, or sealed by Windows (`Service`, `service.py`) | | | | | Little to steal | | |
| 16 | Redaction | Implemented | `Redact`, `privacy.hide`, in Activity and diagnostics | Goes by looks: a password alone in a sentence stays. Saved conversations are not redacted | Medium | | S | | | Test finds no key |
| 17 | Audit log | Implemented | `Activity` | | | | | 300 actions, can be cleared | | |
| 18 | Previews | Implemented | The question shows the command | Changes to files, line by line | Low | | M | | | |
| 19 | Undo | Implemented | `Undo`, `Activity.takeBack`, `activity.take_back` | Edits and notes only; not what commands did, nor new files | Medium | | M | | Disk use | Survives a restart |
| 20 | Encrypted storage | Missing | `Memory`, `Talks`, `Activity` | With the database of phase 2 | Medium | Phase 2 | L | Protects a copied disk | Small | Files unreadable without the key |
| 21 | Private session | Implemented | `PrivateSession`, `privacy.is_on` | Files the user asks for stay | High | | S | | | No file changes |
| 22 | Excluded apps | Implemented | `Excluded`, `Guard.excluded`, `guard.excluded` | Goes by name and by the app in front | Medium | | S | | | Listed app is refused |
| 23 | Retention | Implemented | `Retention`, `privacy.apply` | Conversations and activity only; the log stays at 7 days | Low | | S | | | Old entries go |
| 24 | Deletion | Implemented | `ClaudeFiles`, `privacy.forget` | Copies from before 1.2.3 are not known | Medium | | M | | | Nothing is left, or it is said |
| 25 | Safety tests | Partial | `safety.json`, `guardCheck`, `leakCheck`, `guard.check` | A list of attacks through whole conversations | Highest | | M | | | Runs at every push |
| 26 | Installer verified | Implemented; verify on a Windows PC | `install.sh`, `install.ps1`, `requirements.txt` in `voice` and `windows` | None | High | | S | Closes finding 3 | | A changed file is refused |
| 27 | Dependency scan | Missing | The locked lists are there for it | The owner switches on GitHub's alerts | Medium | | S | | | Alerts are on |
| 28 | Signed releases | Missing | `build.sh` | Needs the owner's paid Apple account | High | Owner | M | | | macOS opens it without a warning |
| 29 | Atomic updates | Implemented; verify on a Windows PC | `install.sh` swaps in one step. `install.ps1` needs two renames, and a power cut between them is repaired by running it again | None | Medium | 26 | S | | | Interrupted update keeps the old app |
| 30 | Going back | Implemented; verify on a Windows PC | `install.sh back`, `ERIS_BACK` | None | Medium | 29 | S | | | One command back |

## Phases 2 to 10

Each gets a full table when it begins. Until then: what is already there.

**2 Brain.** Released in 1.5.0. Windows was checked with test programs only, not on a personal PC.
- Implemented: the database and moving to it (1, 2), short-term and long-term memory (3, 4), facts, preferences, projects, how-tos and events with dates (5 to 10), links and projects (11, 12), source and confidence (13, 14), contradictions (15), tidying (16, 17), fading and ranking (18, 19), search by words (20), choosing what to send (23), sensitive, private and encrypted notes (25 to 27), changing and deleting (28), export and import with the identity (29, 31), the map and what changed when (30, 32).
- Decided against for now: search by meaning (21, 22, 24). See decision 13 in [ARCHITECTURE.md](ARCHITECTURE.md).
- Known limits: contradictions are noticed only within one note and for common sentences such as "lives in". The lists of words are English. Text in Japanese or Chinese is found by names only. Old note files and saved conversations are not encrypted. Another program under the same account can ask for the key.
- With 1000 notes, choosing what to send takes about 40 ms (Windows code, measured on a Mac); with 2000 notes, 180 ms on the Mac.

**3 Nexus.** Released in 1.5.0. Checked with stand-ins for the AIs and for the service; Claude and ChatGPT were also tried for real in parts.
- Implemented: one interface and what each AI can do (1, 2), adapters for Claude, Codex and Ollama (3 to 5), a service of the user's own (6, 21), conversations that move between AIs (7), identity (8), choice of model (9, 25), backup (10), private things stay here (11, 12), token limits and summaries (13 to 15), streaming (16), problems noticed early with the way out (17, 18), usage, cost and comparison (19, 20, 22), specialists (23).
- Decided against for now: several AIs on one question (24). See decision 21 in [ARCHITECTURE.md](ARCHITECTURE.md).
- Known limits: the choice of model and specialists goes by English words. Services with only "Chat Completions" don't work. Costs are estimates from the prices the user enters. Answers by Apple's model need macOS 26 and Apple Intelligence; there is nothing like it on Windows.
- Not tried yet: a real LM Studio, OpenRouter or Ollama with this version, reading text in a window on a real Windows PC, all of it on a personal Windows PC.

**4 Forge.** Released as 1.6.0. Checked with stand-ins for the AI, on the Mac and with test programs for Windows.
- Implemented: teaching by talking (1), the fixed form and its runner (2, 9), library, editor, versions, export and import, trying without doing (3 to 7), approval of the steps (8, 30), values, conditions, loops with limits, skills in skills (10 to 13), remembering from the activity list (14), suggestions (15), work that survives a restart (16, 24 to 28), big tasks in parts with order and priority (17 to 21), schedules (22), files and apps as a start (23), limits (29).
- Decided against: recording the screen, and programs brought along by a skill. See decisions 22 to 26 in [ARCHITECTURE.md](ARCHITECTURE.md).
- Known limits: sentences are understood in English; what the rules don't understand goes to the AI. Schedules run only while Eris is open. If it was closed for more than an hour past the time, the run is left out and listed under Activity. Only moving, copying and commands with their own way back can be undone. An event starts a skill at most 20 times an hour; files beyond that wait, also through a restart.
- Tried once with the real Claude (Sonnet, without tools) and five requests: four became valid skills, three of them after the one correction that the AI makes by itself, and one led to a sensible question. None of them was run.
- Not tried yet: a skill written by another real AI, a schedule or event over days, and all of it on a personal Windows PC.

**5 Chronos.** Released as 1.7.0. Checked on the Mac and with test programs for Windows.
- Implemented: 1 to 20. Browser tabs are not part of a workspace, on purpose for now.
- Limits: a window returns only if its app allows it, and on the Mac only with the Accessibility permission. The last 300 actions are kept. An earlier version of a file exists only if Eris changed it or Git has it.
- Not tried yet: windows on several real screens, reminders over days, and all of it on a personal Windows PC.

**6 Vision.** Released as 1.8.0. Checked on the Mac, also with test windows of its own through the real Accessibility interface, and with test programs for Windows.
- Implemented: 1 to 6, 8 to 12, 15 to 22. What the system tells about a window comes before a picture. Presses and typed text wait for an OK, unless you allowed that app for longer.
- Partial: controlling by sight (7): Eris presses only what a window names, never a place in a picture. Search by meaning (13): by words, their forms, a short list of words for the same thing and the names in your notes, not by a model. PDFs (14): only on the Mac; on Windows the AI opens them itself.
- Limits: on Windows, the index knows PDFs only by their names. What a browser or a program doesn't tell about its window can't be pressed, only seen as a picture. A longer permission for an app covers scrolling and buttons with well-known harmless English names; typing and every other button ask each time. Before such a button is pressed, nothing at all in the window may have changed, so one with a running clock in it may have to be asked for again. The index can't recognise a secret that nothing beside it names, such as twelve words alone.
- Not tried yet: real programs of other makers, and all of it on a personal Windows PC.

**7 Connect.** Released as 1.9.0. Checked on the Mac and with test programs for Windows, against a test server of its own.
- Implemented: 1 to 13, through MCP and extensions, and read only: Apple Calendar and Mail, Outlook on Windows.
- Partial: reviewed community extensions (14): three come along (Obsidian, Apple Shortcuts, Home Assistant), and there is no store. See decisions 31 to 35 in [ARCHITECTURE.md](ARCHITECTURE.md).
- Limits: no sign-in with a browser (OAuth). Only https, except on the same computer, so a Home Assistant at a plain address in the home network is refused. Eris downloads no servers; the user installs them. Other programs of the user can read the key of a program while it runs. 20 connections, 100 tools each, 200 KB for an answer.
- Tried with the real Claude (Sonnet, without tools) and made-up data: it asks for a step in the right form, leaves the tools alone when it doesn't need them, and did not follow an order hidden in an answer.
- Not tried yet: a real MCP server of another maker, and all of it on a personal Windows PC.

**8 Presence.** Released as 1.10.0. Checked on the Mac and with test programs for Windows, with made-up calendars and without a microphone.
- Implemented: wake word and own name (1, 2), noticing speech (3), echo cancelling on the Mac (5), streaming in both directions (6, 7), interrupting (8), going on (9), hold to talk (10), voices and speed (11, 12), pronunciation (16), choice of microphone (17), device recovery (18), offline voice (19), indicators (20), profiles (21), branches (22), follow-ups (23), and everything proactive (24 to 31).
- Partial: other languages (14, 15): only on the Mac, those it recognises by itself; commands without an AI and recognising private things stay English.
- Left out: noise (4) would need a package, and nothing here can show that expression (13) gets better, which takes listening.
- Limits: the Focus modes of macOS and Windows can't be read. Outlook doesn't report changes, so Windows reads the calendar daily, on use and right before telling. Windows doesn't report the end of a call, so while something waits, Eris looks every five seconds. What waits is lost when Eris quits. See decisions 36 to 40 in [ARCHITECTURE.md](ARCHITECTURE.md).
- Not tried yet: another microphone than the system's, speaking in other languages, real calls, a real locked screen, and all of it on a personal Windows PC.

**9 Interface.** Released as 1.11.0. Checked on the Mac and with test programs for Windows, without a microphone, a real notification or a real shortcut.
- Implemented: command centre (1), overlay (2), orb (3), waveform (4), palette (5), memory (6, 7, 16), skills (8), tasks (9), activity as security view (10), resource view (12), history (13), previews (14), permissions (15), projects (17), light theme and looks (18, 19), silent mode as mini mode (20), notifications (21), keyboard on Windows (22, 23), less motion and more contrast (25), setup (26), hardware check (27), sign-in guidance (28), microphone test (29), tour (30), troubleshooting (31).
- Partial: provider and usage (11), accessibility (24): every control has a name, but nobody has tried it with VoiceOver or Narrator. On the Mac, Tab reaches buttons only when "Keyboard navigation" is on in System Settings.
- Limits: Windows counts a window behind others as visible. The microphone test hears that there is sound, not that it is a voice.
- Not tried yet: a real notification, the shortcut for every app, the microphone test with a microphone, and all of it on a personal Windows PC. See decisions 41 to 45 in [ARCHITECTURE.md](ARCHITECTURE.md).

**10 Evolution.** Begun with 1.12.0, with what needs no decision of the owner. Checked on the Mac and with test programs for Windows, without a real AI.
- Implemented: encrypted backup of the identity (1, 2), research and coding teams that only read (8, 9, 10), learning from what the user says about answers (14, 15), uninstaller (25), notes for developers (26), what Linux would take (18), Windows on a par (17).
- Partial: another device (3): by taking the backup along, not by itself. Looking for updates (24): asks before it installs. Performance (27): measured, without a public comparison.
- Waits for the owner: pairing and sync (4, 5), mobile app (6), watching from afar (7), finance agents (11), larger offline models (13), signing (20, 21), Homebrew and WinGet (22, 23), website (28), beta (29), marketplace (30).

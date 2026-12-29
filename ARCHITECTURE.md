# Architecture

How Eris is built today (1.12.1). What is planned is in [ROADMAP.md](ROADMAP.md).

## Processes

Eris is one small native app that starts helpers only when it needs them.

| Process | Runs | Lives |
|---|---|---|
| Eris | Swift app on the Mac, Python and PySide6 app on Windows | Always |
| AI agent | `claude`, or `codex` for ChatGPT, local models and a service of the user's own | Starts when the user begins to talk. Closed after 15 quiet minutes, two in Eco mode |
| Voice | [server.py](voice/server.py) with Kokoro, shared by both versions | Starts when it is first needed. Closed after ten quiet minutes, one in Eco mode, never in Performance mode |
| Speech recognition | macOS itself; Whisper inside the app on Windows | On demand, or while the wake word is on. Whisper leaves like the voice |

There is no server, no database and no account of our own. Eris talks to GitHub to look for updates; everything else goes through the chosen AI agent.

## One request

1. [HoldKey](Sources/HoldKey.swift), the wake word in [Listener](Sources/Listener.swift) or the text box starts it. The agent and the voice load while the user is still talking.
2. [main.swift](Sources/main.swift) first tries what needs no AI: silent mode, stopping, answering a question of consent, a [skill](Sources/Teach.swift), then [Quick](Sources/Quick.swift) for everyday commands.
3. Otherwise [Brain](Sources/Brain.swift) adds the notes that fit from [Memory](Sources/Memory.swift) and sends the request to the agent through [Provider](Sources/Provider.swift).
4. Before the agent acts, it asks the app. [Guard](Sources/Guard.swift) answers: go ahead, run it in a box that macOS enforces, or wait for the user. Every action lands in [Activity](Sources/Activity.swift).
5. The reply streams back. [Speaker](Sources/Speaker.swift) says each sentence as soon as it is complete.

## The planned modules, and where they are now

The specification names nine modules. They are logical parts of one app, not services.

| Module | Today, on the Mac | On Windows |
|---|---|---|
| Core | `main.swift`, `Settings`, `Quick`, `Updates`, `Log`, `Checks` | `eris.py`, `settings.py`, `quick.py`, `updates.py`, `files.py`, `log.py`, `win.py` |
| Brain | `Memory`, `Recall`, `Vault`, `Portable`, `Backup`, `Database`, `MemoryView`, `BrainView`, `Talks` | `memory.py`, `recall.py`, `vault.py`, `portable.py`, `backup.py`, `backupcard.py`, `memorymap.py`, `brainview.py`, `talks.py` |
| Nexus | `Brain`, `Provider`, `Codex`, `Routing`, `Health`, `Handover`, `Service`, `Compare`, `Usage` | `brain.py`, `provider.py`, `codex.py`, `routing.py`, `health.py`, `service.py`, `compare.py`, `usage.py`; the handover is in `talks.py` |
| Forge | `Skill` (the form), `Forge` (the library and what an approval covers), `Teach`, `Worker` (the runner), `Triggers`, `SkillsView`, `SkillCheck` | `skill.py`, `forge.py`, `teach.py`, `worker.py`, `triggers.py`, `skillsview.py` |
| Sentinel | `Guard`, `Permission`, `Privacy`, `Activity` | `guard.py`, `box.py`, `permissions.py`, `privacy.py`, `activity.py` |
| Chronos | `Chronos` (the store), `Workspaces`, `Places`, `Timeline`, `Kept`, `EventList`, `Versions`, `Summary`, `Resume`, `TakeBack`, `Talks`, and undo in `Activity` | `chronos.py`, `workspaces.py`, `places.py`, `timeline.py`, `kept.py`, `eventlist.py`, `versions.py`, `summary.py`, `resume.py`, `takeback.py`, `talks.py`, and undo in `activity.py` |
| Vision | `Look`, `Reading` (the sentences, and what counts as an error), `InFront`, `Selected` (and the clipboard), `Fault` (and the mark on the screen), `FileIndex`, `Find`, `Reader` (files) | `look.py`, `reading.py`, `infront.py`, `selected.py`, `fault.py`, `mark.py`, `fileindex.py`, `find.py`, `reader.py` |
| Connect | `Diary` (calendar and email, read only), `Connections` (what the user connected, keys, health), `Mcp` (the protocol), `Use` (tools in a conversation), `ConnectionsPage`, `Extension` (the form), `Extensions` (what is installed), `ExtensionsCard` | `diary.py` (Outlook), `connections.py`, `mcp.py`, `use.py`, `connectionspage.py`, `extension.py`, `extensions.py`, `extensionscard.py` |
| Presence | `Moments` (the only place that decides whether Eris may say something unasked: aloud, on the screen, later or not at all), `Briefing`, `Ahead` (before an event, routines), `MomentsView` | `moments.py`, `briefing.py`, `ahead.py` |
| Voice | `Listener`, `Speaker`, `HoldKey`, `StopKey`, `Silent`, `Microphones`, `Languages`, `Pronunciation`, `Manner`, `Liking` | `listener.py`, `wakeword.py`, `speaker.py`, `audio.py`, `holdkey.py`, `silent.py`, `microphones.py`, `pronunciation.py`, `liking.py`, `manner.py` |
| Interface | `CommandCentre`, `Orb*`, `Onboarding`, `SettingsPanel`, `Style`, `FlowingText`, `Overview`, `Projects`, `Wave`, `Suited` (what suits this computer), `MicrophoneTest`, `Helping` (tour and check-up), `Palette`, `Reach` (shortcut and notifications) | `window.py`, `orb*.py`, `panels.py`, `style.py`, `overview.py`, `projects.py`, `projectsview.py`, `wave.py`, `suited.py`, `suitedcard.py`, `microphonetest.py`, `helping.py`, `helpcard.py`, `palette.py`, `paletteview.py`, `reach.py`, `reachcard.py` |

Careful with names: the file `Brain` runs the AI, so it belongs to Nexus. The module Brain is the memory.

## What is stored

| What | Mac | Windows |
|---|---|---|
| Settings | `UserDefaults`, `app.eris.assistant` | `%LOCALAPPDATA%\Eris\settings.json` |
| Memory (SQLite) | `~/Library/Application Support/Eris/memory.db` | `%LOCALAPPDATA%\Eris\memory.db` |
| Skills with their last 20 versions, and work that is not finished (SQLite) | `~/Library/Application Support/Eris/forge.db` | `%LOCALAPPDATA%\Eris\forge.db` |
| Workspaces (50), decisions and bookmarks (500 each) (SQLite) | `~/Library/Application Support/Eris/chronos.db` | `%LOCALAPPDATA%\Eris\chronos.db` |
| Names, dates and words of the files in folders the user chose (SQLite, 20,000 files), off until then | `~/Library/Application Support/Eris/files.db` | `%LOCALAPPDATA%\Eris\files.db` |
| Files of the extensions, and what the user filled in for them | `~/Library/Application Support/Eris/extensions` | `%LOCALAPPDATA%\Eris\extensions` |
| Notes up to 1.2.4 (Markdown), only read once | `~/Eris/memory` | `Eris\memory` in the home folder |
| Conversations (200), activity (300), usage (7 days), log (400 KB) | `~/Library/Application Support/Eris` | `%LOCALAPPDATA%\Eris` |
| Connections (20), with their tools and what was approved, without keys | `~/Library/Application Support/Eris/connections.json` | `%LOCALAPPDATA%\Eris\connections.json` |
| Keys of the connections | Login keychain, `app.eris.connections` | `settings.json`, sealed with DPAPI |
| What programs of connections keep, a folder for each | `~/Eris/connections` | The same |
| Key of the user's own AI service | Login keychain, `app.eris.ai-key` | `settings.json`, sealed with DPAPI |
| What edited files and notes held before, for undo (100 MB) | `~/Library/Application Support/Eris/undo` | `%LOCALAPPDATA%\Eris\undo` |
| The sound of the short answers to its name | `~/Library/Application Support/Eris/sounds` | `%LOCALAPPDATA%\Eris\sounds` |
| Work and reports | `~/Eris/workspace`, `~/Eris/reports` | The same |

All of it is plain text that only the user's account can reach. Only private notes and the key are encrypted.

## Differences between the platforms

- **Two code bases.** The Mac app is Swift, the Windows app is Python. They share the voice and [phrases.json](tests/phrases.json), which holds both to the same understanding of speech. The safety rules are written twice as well, and [safety.json](tests/safety.json) holds both to the same answers. [skills.json](tests/skills.json) does the same for skills.
- **The box.** macOS confines commands with `sandbox-exec`, Windows with an AppContainer ([box.py](windows/box.py)). Both are tried when the app opens; where they do not hold, commands wait for the user. The one on Windows is used only before anything of the user's or from the web was read.
- **Speech.** macOS recognises speech itself. Windows runs Whisper.

## Decisions

1. **Two native apps, no Electron.** Smaller and quieter when idle. The price is that features are written twice, Mac first.
2. **The AI is a command-line agent, not an API key.** People use the plan they already have, and Eris holds no credential for them. The one exception is the key of a service of their own (decision 19).
3. **The app decides, not the AI.** Rules in a prompt can be talked away. `Guard` is code.
4. **The voice is a process of its own.** It can be dropped to free its memory, a crash does not take the app along, and its GPL part (espeak-ng) stays apart from our MIT code.
5. **The self-check is part of the app.** `--self-check` runs on the user's own Mac before an update is installed, and needs no Xcode. It lives in `Checks` and `SafetyCheck`, or in each file on Windows.
6. **Memory is one SQLite file** (phase 2), with the SQLite that macOS and Python bring along. All old Markdown notes move in one transaction, which ends only if every note reads back the same. The old files are never changed. A damaged database is never replaced: the app says so and leaves it alone. Only the app opens the file. The AI reads a whole note with `eris-note`, which looks like a command and is answered by the app.
7. **Load on first use** (phase 0). The voice no longer starts with the app. Whoever talks waits no longer than before, because it loads while they speak.
8. **The log takes only texts written in the program** (phase 0). Filtering secrets out of free text always misses one. So on the Mac the compiler refuses anything else (`StaticString`), and on Windows the self-check reads the code and refuses it. The price is less detail in bug reports.
9. **A mode is a set of limits, not a second way of working** (phase 0). `Guard` does not know the modes, and the safety cases run in all three.
10. **A permission is narrow, and only the user's hand gives it** (phase 1). It covers one folder, one site, controlling one app or one exact command, never a kind of command. What is serious stays out of it: an app or command that sends, pays, deletes or changes the system is asked each time. The memory map shows these permissions, but they are not notes, because the AI can write notes. Nothing the AI runs may hold the key or press the button.
11. **The app decides where a note came from, not the AI** (phase 2). It goes by what the AI has read in the conversation. How sure a note is follows from its sources, so it is not stored: what the user said is sure, what a page or message said is not. What was read could plant a note, so then a note waits for an OK. The exception is one with only the user's words, in their order, from a request that states something and doesn't ask. Doubt goes along when a note is renamed or copied. A question too long for the pop-up can only be allowed in the window that shows all of it.
12. **Private notes are sealed one by one** (phase 2). The app splits off sentences about health, money and the like, and what the user calls private. A sealed note is one encrypted text with nothing readable but its dates. On the Mac, AES-GCM with a key in the login keychain, which Apple's `security` keeps: a build without a paid certificate loses access to its own keychain items with every update. On Windows, DPAPI. An online AI gets a neutral name such as `private-3fa2c1`, and the note only with an OK, each time. Links and projects that name a private note are left out of the other notes it gets. What an AI writes after reading a private note becomes private as well, unless it only repeats the user. When a note becomes private, its earlier lines and undo files in the activity go.
13. **Memory is searched by words, not by meaning** (phase 2). Measured with `tests/recall.json`: 24 notes, 24 questions that share a word with their note, 14 that don't. Searching words (SQLite FTS5) finds the right note among the first three for 24 of 24 and 2 of 14. Apple's `NLEmbedding` finds 20 and 6, `NLContextualEmbedding` 17 and 7, and both rate wrong notes as high as right ones, so they would send unfitting notes with ordinary requests. A better model is a download of its own and stays loaded. Instead, the AI writes other names for each note, gets the list of names at the start of a conversation, and can search with its own words through `eris-note`.
14. **The memory is tidied by rules, without an AI, and nothing vanishes** (phase 2). What is known isn't saved twice. When the user corrects something that can have only one value ("she lives in Berlin now"), the old sentence moves into the note's past. Without a sign of a correction, both stay and the AI is told to ask. Old notes fade: they are sent later, never deleted.
15. **A memory file counts as written by a stranger** (phase 2). Import cuts everything to size, never takes over "you told me this", and can be undone.
16. **Every AI looks the same to the app** (phase 3). `Provider` says what each one can do, and the rest of the app asks that, never for a name. Each reports the same events. So one that is added needs no change to the rules.
17. **What is private stays with the AI that has it** (phase 3). When a conversation moves to another AI, for a backup, a specialist or by choice, the app writes the summary itself and leaves out what is private and everything after it, because a follow-up can repeat it in words no list knows. A private request never moves to another online AI, not even with an OK. Any other move to another company asks once per conversation, unless the user chose that AI for it.
18. **The app chooses the model by rules, not by asking a model** (phase 3). A question to an AI about which AI to ask costs time and tokens each time. Within a conversation it only moves up, because every change makes the AI read everything again.
19. **The user's own service goes through Codex** (phase 3), so it obeys the same rules, and Eris needs no second agent and no proxy such as LiteLLM. It must therefore speak "Responses"; those with only "Chat Completions" don't work. The key belongs to one address and reaches Codex as an environment variable, never as an argument that other programs could see.
20. **Apple's model on the Mac only looks things up** (phase 3). It can't be trusted to say when it doesn't know. So the app decides which questions it gets, and drops an answer whose facts are not in the note.
21. **Several AIs don't discuss with each other** (phase 3). It costs a multiple, and no test here has shown that the answers get better. The user can ask one by name for a second opinion instead.
22. **A skill is data, not a program** (phase 4). It is JSON with nine kinds of step, all of which Eris can do anyway. An unknown word makes the whole skill invalid, because it could be a condition with a typing mistake. The AI that wrote it is told what is wrong and gets one chance to correct it before the user hears of it. Skills in the open `SKILL.md` form can be read, but only as instructions for the AI: scripts that come with them are left out.
23. **Approving a skill allows what its steps say, not what they turn into** (phase 4). The approval belongs to the exact text of the skill, so any change needs a new one. `Guard` judges each step again when it runs. The approval covers only what was readable in the step; a command into which a value was filled, and whatever deletes, replaces or could replace, sends, pays, installs or changes settings, is asked each time.
24. **What is unsure after a crash is not repeated** (phase 4). Each step is written down before it starts and after it ends. If Eris ended in between, a harmless step runs again; for any other it asks, because it may already have happened.
25. **Nothing waits by asking the clock** (phase 4). On the Mac, one alarm is set for the next schedule, and macOS reports files and apps. Windows looks at the clock and the open apps in the tick that Eris has anyway, and lets the system report files.
26. **Suggestions keep a fingerprint, not the request** (phase 4). A request made for the third time is recognised by a hash of its words.
27. **The timeline is not stored** (phase 5). It is put together from the activity, the notes, the conversations and what was kept, when somebody asks. So deleting something deletes it everywhere, and there is no second record of the user's day.
28. **Undo never overwrites newer work** (phase 5). Eris notes the size and the time of a file as it left it, not what it says. If that has changed since, the file stays as it is and is named.
29. **Git is only read** (phase 5). A folder from a stranger can carry settings that start programs, so Eris runs Git without them, without the network and with a limit on time and output. An earlier version is written as a new file beside the present one.
30. **Workspaces keep no window titles** (phase 5). A title says what someone works on. The place and the size are enough to put a window back.
31. **Eris itself talks to connections, not the AI** (phase 7). So every AI can use them, and each step goes through `Guard`. MCP inside Claude and Codex stays off. The client is our own, without a package.
32. **A connection is approved word for word, a tool as it was seen** (phase 7). The approval belongs to the exact command or address, a tool's to all that the server said about it. If either changes, it is off again.
33. **A program of a connection has a smaller box than a command** (phase 7). It may use the internet if the user allows it, so it reads nothing of the user's but the files it was started with and one folder that the user names. Its key reaches it as an environment variable, because servers know no other way. Other programs of the same user can read that while it runs. A key for an address never leaves Eris except to that address.
34. **An extension is data, and has to name what it uses** (phase 7). It can bring skills and connections, never code that runs inside Eris. What it uses and doesn't name is refused, and so is what it names and doesn't use, so the list the user sees is neither short nor padded. The one OK approves each skill and connection through the approval these have anyway. Nothing is unpacked before all names have been checked: the files are read into memory first.
35. **No store** (phase 7). The reviewed extensions come along with Eris, in `extensions/`. A list that Eris would load from the internet could change after the review.
36. **One place decides what Eris says unasked** (phase 8). `Moments.verdict` knows the kind of remark and what is going on, and answers aloud, on the screen, later or not at all. Nothing else may speak by itself. Eris's own ideas are off until the user chooses them, and come at most once in half an hour. No AI is asked for any of it.
37. **Nothing private is said aloud unasked** (phase 8). A briefing counts, and a word before an event gives only the time. The full text is on the screen and is not saved.
38. **A manner is tone, not a rule** (phase 8). The user's own description reaches the AI as marked text after all rules, and `Guard` doesn't know about it.
39. **A branch is a copy** (phase 8). The first conversation stays as it is. What it had read counts for the copy too, so no question disappears by branching or by opening a saved conversation again.
40. **Speech stays on the computer** (phase 8). Only languages that macOS recognises on the device are offered. Windows would need a larger model, so it says that it hears English only.
41. **The palette only searches** (phase 9). What is typed there never becomes a request. A choice goes the way of the same button or sentence, so every question stays, and nothing in it approves or deletes anything. A sentence that could reach an AI may not be listed; the checks make sure of that.
42. **A notification says what kind, never what** (phase 9). The system keeps notifications and shows them on a locked screen, so the texts are fixed and have no buttons. They are off until the user chooses them.
43. **Eris measures itself only while somebody looks** (phase 9). The overview and the microphone test end when their page is left, closed or out of sight.
44. **A recommendation, not an installation** (phase 9). The card for the first start names what is there and what fits. It downloads nothing, and leaves an AI that works as it is.
45. **Colours have names** (phase 9). `Style.swift` and `style.py` hold them for both themes, and no view uses a colour of its own. Dark stays the default. The orb, the memory map and the pop-up over other apps are dark in both, because light that is added up can't be seen on white.
46. **What you like is what you said** (phase 10). “Shorter next time” is kept in the user's words or a fixed text, at most 20 of them, and reaches the AI like a manner: as marked text after all rules. Nothing is guessed or counted, and nothing is kept in a private session. Only a fixed list of topics is understood, so nothing that was read can get in.
47. **A backup can only add** (phase 10). It is encrypted with a password that Eris never keeps, and still read like a file from a stranger: nothing in it replaces, allows or approves anything. Keys, permissions, conversations and the choice of AI are not in it.
48. **A team is counted by the app** (phase 10). The user agrees once to a number of requests and look-ups, and the app stops what goes beyond. The role that uses the web knows nothing of the conversation or the notes; the one that reads files has no web; the other two have no tools. What would need an OK is refused instead of asked.

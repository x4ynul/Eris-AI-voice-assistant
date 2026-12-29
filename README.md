# Eris

A voice assistant for Mac and Windows that does things instead of just talking about them. Say its name, and a glowing orb appears, listens, answers out loud, and gets on with the job: opening apps, working with files, searching the web, writing research reports.

![Eris answers a question about tomorrow, then asks before it deletes files](docs/demo.gif)

*The Mac app's own interface, with an invented conversation.*

- **Your AI.** Works with Claude, ChatGPT, or a model running on your own computer.
- **Your name for it.** It asks what you want to call it the first time it opens.
- **Talks like a person.** A natural British voice that runs on your computer, with four British ones and 50 others to choose from. Its commands are in English. On a Mac you can also ask in other languages.
- **Remembers.** Tell it something once, and it keeps a linked note on your computer. The command centre draws them as a map, where you can search them and add your own by typing or speaking.
- **Learns.** "When I say movie time, dim the screen, turn on silent mode and open Netflix." It shows you the steps, and after your OK it does them whenever you say so, at a set time, or when a file lands.
- **Picks up where you left off.** "Where were we?", "What happened with the podcast this week?", "Save this as my podcast setup." It reopens your apps, keeps your decisions, sums up your week, and takes back everything a request changed if you don't like it.
- **Quick.** Everyday commands such as volume, play, pause, opening apps or the command centre, and timers usually happen at once, without the AI or the internet. When it isn't sure what you mean, the AI takes over.
- **Multitasks.** Long jobs move to the background, and it tells you when they are done.

## See how it works

![You speak or type. Everyday commands happen at once. Skills and requests to your AI pass a safety check: harmless actions happen, risky ones wait for your OK](docs/how-it-works.svg)

Eris picks the shortest way to get something done. A simple command like "volume up" needs no AI at all. A skill repeats steps you have approved. Everything else goes to the AI you chose, together with the few notes that fit. What a skill or your AI wants to do passes the same safety check first.

### The memory map

![The memory map in motion: it turns, flies to a note about a trip to Lisbon, shows what Eris knows and where it comes from, and flies on to the next](docs/memory-map.gif)

*The Mac app's own interface, with invented notes.*

Everything Eris remembers, drawn as a living network around its core. Each colour is a kind of note, and each line a link between two of them. Turn it, zoom in, or click a note to read, change or forget it. What you have allowed for longer hangs in the same map, so you can take it back there.

### Memory

![What you say becomes a linked note in a database on your computer. Later, only the notes that fit a request go to your AI, and private notes need your OK](docs/memory.svg)

Tell Eris something once, and it keeps a short note, linked to what it already knows. The notes stay in a database on your computer. Your AI gets the ones that fit a request and a list of note names, not the whole memory. Private notes are encrypted, and an AI on the internet has to wait for your OK to read one.

### Skills

![Eris at the top with three example skills: Movie time starts when you say so, File new PDFs when a file lands, and Morning briefing at a set time. Each runs its steps from top to bottom](docs/skills.svg)

Explain something once in your own words, or do it together and say "remember how you did that". Eris turns it into a skill: a list of plain steps that starts when you say so, at a set time, or when a file lands or an app opens. You see every step before you approve it. The three skills in the picture are examples.

### Safety

![Five levels of actions. Public and everyday ones usually just happen, files and personal ones are checked each time, and serious ones such as deleting or sending always ask](docs/safety.svg)

An assistant that can act needs limits that hold. The app checks every action itself, whichever AI you use, and the serious ones wait for you every time. The details are under [Safety and privacy](#safety-and-privacy).

## Install

### Mac

```bash
curl -fsSL https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/install.sh | bash
```

You need a Mac with Apple silicon and macOS 15 or later. The installer downloads the latest release and about 400 MB for the voice, and puts Eris in `~/Applications`. The voice uses about 1 GB of memory while in use and unloads after ten quiet minutes. At every start and once a day, Eris asks GitHub whether there is a newer release, and shows **Update** at the top of its window if so. The same command also updates it. The app is not signed with an Apple certificate, which is why there is no ready-made download to double-click.

### Windows (preview)

The Windows version can do what the Mac version can, but nobody has used it on a real PC yet, so expect rough edges. Please [report](https://github.com/x4ynul/Eris-AI-voice-assistant/issues) what breaks. Three things differ:

- Its box for unknown commands is new and stricter than the one on the Mac, so Eris asks for your OK more often.
- Talking over it is off at first. Switch on **Talk over it** in the settings, under Listening, if you use headphones. With speakers it can hear itself.
- Calendar and email come from the classic Outlook app. The new Outlook does not let other programs look in.

In PowerShell:

```powershell
irm https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/windows/install.ps1 | iex
```

You need 64-bit Windows 10 (1809) or later on an Intel or AMD processor. The installer downloads about 1 GB for the voice, speech recognition and Python, and adds Eris to the Start menu. It does not need administrator rights. Run the same command to update, or press **Update** at the top of the window when it appears. If something goes wrong, press **Copy diagnostics** under **Activity** and paste that into your report. If Eris does not start at all, attach `%LOCALAPPDATA%\Eris\log.jsonl`.

### Updating, and going back

An update is downloaded and checked first. The version you have stays as it is until the new one takes its place, and it is kept in case you want it back. To go back on a Mac:

```bash
curl -fsSL https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/install.sh | bash -s back
```

On Windows:

```powershell
$env:ERIS_BACK = 1; irm https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/windows/install.ps1 | iex
```

Do it again to return to the newer version. Your settings, notes and conversations stay the same either way. The exception is going back to 1.2.4 or older: those versions know only the note files from before the move to the database, and nothing Eris learned since.

### First launch

When Eris opens, it asks for a name and which AI to use. If that AI still needs installing or signing in, press **Set up…** and it opens Terminal or PowerShell on the right command. A card shows what your computer has and suggests an AI and a mode. It installs and downloads nothing.

On a Mac, the next page asks for what macOS has to allow: the microphone, speech recognition and, if you want Eris to click, type, scroll, change the brightness or control music, Accessibility. Then it asks you to try it with "What time is it?", which works without the AI. Windows does not ask, but **Settings > Privacy & security > Microphone** must let desktop apps use it.

## Use

| To | Do this |
|---|---|
| Wake it by name | Switch on **Wake on "Eris"** at first launch or in the settings, then say any sentence with its name in it: "What's the weather like, Eris?" Or say only the name: it answers, and then you ask |
| Wake it by keyboard | Hold either Option (⌥) key, or Ctrl on Windows, for two seconds, then talk |
| Type instead | Open the command centre from the menu bar, or the notification area on Windows |
| Find anything | Press ⌘K (Ctrl+K on Windows) in the command centre and type: pages, settings, skills, workspaces, conversations and commands. It only searches; nothing you type there goes to an AI. A shortcut for every app can be switched on in the settings, under **Listening** |
| Interrupt | Press ⌃⌘⎋ (Ctrl+Alt+Esc on Windows) anywhere to stop everything. Or click the orb, press Escape in the command centre, or hold the key and say "be quiet". "Stop" ends everything, including background work. To end one task, say "cancel the research". With the wake word on, you can also talk over it (on Windows, switch on **Talk over it** first): say its name and your request, or just "stop". While it speaks, "stop" only ends the talking, and "stop everything" ends background work too. Other people who say "stop" or a name like Iris can interrupt it as well |
| Show it something (every AI) | "Look at this", "what's on my screen?". It reads the names and texts in the window in front. Only if those say too little, or you ask how something looks, Claude and ChatGPT get one picture of it, and a local model the text in that picture. On the Mac, reading needs the Accessibility permission; without it you get the picture. After that, more actions in the same conversation need your OK |
| Work with text you selected | "Explain what I selected", "translate the selection into German", "fix the spelling of the selected text". You see the new text, and it replaces the old one only after your OK. In programs that don't allow that, say "copy that" and paste it yourself |
| Use the clipboard | "What's on my clipboard?", "translate what I copied", "copy that" for the last answer. Eris reads the clipboard only when you ask, and never what a password manager marked as secret |
| Get the text out of a picture | "Copy the text in this window", "what does receipt.png say?". It is read on your computer |
| Understand an error | "What does this error mean?" The AI gets only the text of the error. Then say "show me where" |
| Have it press and type | "Press Save in this window", "type hello into the search field", "choose Dark in the appearance menu", "fill in this form". Each step waits for your OK. You can allow one app for longer; that covers scrolling and buttons that are known to be harmless, such as "Bold" or "Next page". Typing and any other button ask each time, and so does everything in a browser, a chat, a bank or the system settings |
| Make it light | Choose **Light** or **As the system** under **Orb** in the settings. The orb keeps a dark pane, because it glows |
| Move the orb | Drag it. Its size, colour and position are also in the settings |
| Read instead of listen | Say "silent mode", or a phrase you choose in the settings, or switch it on at the top of the command centre. Answers appear as text at the top of the screen, and a small button stays on screen: click it to talk, drag it anywhere, right-click it to leave |
| Get its best work | Say "deep dive" in the request, or press **Deep dive** beside the text box before you ask. With Claude it uses the strongest model and helpers that work in parallel; with ChatGPT and local models it only thinks harder. It is slower and uses much more of your plan |
| Have it remember | Just say it: "my dog is called Rex", "the tax files are in Documents". See, search, change and delete notes under **Memory** at the top of the command centre. **Changes** shows what it learned and when |
| Teach it something | "When I say movie time, dim the screen and turn on silent mode", "every weekday at 8, tell me the weather". Or do something with it first, then say "remember how you did that". It shows the steps and saves them after your OK |
| Run, see or change a skill | Say its phrase or "run movie time". **Skills** at the top of the command centre lists them all. **Try** shows what one would do now, without doing it; the three dots hold earlier versions and **Export…** |
| Connect a service or program | Open the settings, then **Connections**, and add the address or the program of an “MCP” server, for example of your notes app. You see word for word what it does, then switch on the tools you want. After that, say "search Notion for the boiler". "What can Notion do?" and "disconnect Notion" work, too |
| Add an extension | Open the settings, find **Extensions** under **Connections** and choose one that comes along, such as Obsidian, or press **From a file…**. You see each step and permission before you add it. [How to make one](docs/EXTENSIONS.md) |
| Get a big task done | "This is a big task: …" The AI splits it into parts, you see them, and after your OK they run in the right order. If you quit, it goes on the next time Eris opens |
| Keep something private | "Keep this between us: …" or "privately, remember that …". Eris also recognises much about health, money and the like by itself |
| Take the memory along | **Memory**, then the button with the three dots: **Export…** and, on the other computer, **Import…**. The file works on Mac and Windows |
| Ask about your day (Claude) | "What's on tomorrow?", "When is my dentist appointment?", "Any new email from Anna?" Switch this on first, in the settings under **AI**. It changes nothing without your OK. It uses the calendars in Apple's Calendar app and the inbox in Apple's Mail app, so add a Google or Microsoft account there. On Windows it uses the classic Outlook app |
| Go back to an earlier conversation | Press the list button above the conversation. You can search, reopen and delete saved conversations there |
| See what it uses | Open the settings and choose **AI**. With a Claude plan you see how much of your 5-hour and weekly limits is used |
| Keep nothing of a conversation | Press the crossed-out eye at the top of the command centre, or say "Start a private session". Say "End the private session" to leave it |
| Find a file by what it says | Say "index my Documents folder" once, then "find the contract with the landlord" or "which document mentions Lisbon?" |
| Ask about a file | "Summarise report.docx", "what does the contract say about notice?", "compare old plan.docx with new plan.docx" |
| Keep an app out of it | Open the settings, choose **Privacy** and add the app under **Excluded apps** |
| Change the voice | Open the settings and choose one of 54 under **Voice**. **Add voice…** takes a `.pt` or `.bin` voice made for Kokoro. Eris copies only the numbers in it and never runs anything from the file |
| Save battery, or get more speed | Open the settings and choose a **Mode** under **Voice**. **Eco** does one thing at a time and frees memory soon. **Balanced** is the normal one. **Performance** allows six requests at once and keeps the voice loaded. All three ask for your OK in the same cases |
| Start it with your computer | Switch on **Start at login** in the settings, under **Voice** |
| See what it did | Press **Activity** at the top of the command centre. Take back notes and file edits there, or copy error details for a bug report |
| Pick up where you left off | "Where were we?", "What did I do yesterday?", "What happened with the podcast this week?" **Memory**, then **Timeline** shows all of it |
| Keep a set of apps together | "Save this as my podcast setup", then "open my podcast setup". Windows go back to their places where the app allows it. **Skills** lists them all |
| Keep a decision or a place | "Remember that we decided to use blue for the podcast", "What did we decide about the podcast?", "Bookmark this as pilot", "Open the bookmark pilot" |
| Take everything back | "Undo all of that", or **Undo all of it** under **Activity**. What you changed yourself since then stays as it is |
| Sum up a day or a week | "Sum up my week", "Every Friday at 5 pm, sum up my week". For reminders of dates in the memory, switch on **Remind me of dates** in the settings |
| Hear a name said right | "Say Nguyen as Win". The text stays as it is. "Forget how to say Nguyen" takes it back, and the settings list all of them under **Voice** |
| Give it another manner | Open the settings and choose **Butler**, **Brief**, **Warm** or your **Own** description under **Voice**. It changes words and pace, never what Eris may do |
| Say how you like answers | After an answer: “that was too long”, “shorter next time”. Or any time: “always give me metric units”, “don't use bullet points”. “How do I like your answers?” lists them; each has a button to remove it in the settings under **Voice** |
| Have a team look into it | "Have a team look into heat pumps": one part searches, one checks, one writes. "Have a team review the podcast project" does the same with a folder, only with Claude, and changes nothing. Before it starts, Eris says how many requests it may take at most |
| Take Eris along | **Back up everything** in the settings, under **Privacy**. The file is encrypted with your password. **Restore a backup** shows what it would add before anything changes. Conversations, keys and permissions are not in it |
| Try a conversation another way | "Go back to when we talked about the budget and try another way". The first conversation stays as it was |
| Choose the microphone or the language | Open the settings, then **Listening**. The Mac offers each language that it recognises by itself. Eris answers aloud in French, Spanish, Italian, Portuguese and Hindi, and in English otherwise. Windows hears English only |
| Speak up, or keep quiet | "Brief me", "Be proactive", "Set quiet hours from 10 pm to 7 am", and after a remark "Why do you tell me this?" or "Don't tell me that again". It is off until you choose it, in the settings under **Listening** |
| Get a notification | Switch on **Notifications** in the settings, under **Listening**. They come while the command centre is out of sight, and say only what kind of thing it is, never what it is about |
| See what Eris is doing | Open **Activity**. At the top: what is at work, what waits for you, what you allowed for longer, and how much memory and processor Eris uses |
| See all of a project | "Show me my projects", "Show me the podcast project". Its note, workspace, folders and history are on one page of the memory window |
| Learn what it can do | "Show me around". Seven things to try, ticked off as you do them |
| Find out why something doesn't work | "Something isn't working". Eris checks the microphone, permissions, voice, AI, internet and connections, and names the first step that helps. **Test** under **Listening** shows whether the microphone hears you; nothing is recorded |
| Find an earlier version of a file | "Are there earlier versions of report.txt?", "What are the latest commits in the podcast project?" It only finds what Git or Eris itself has kept, and puts it beside your file |
| Set a timer | "Set a pasta timer for ten minutes", "how long is left on the timer", "cancel the timer". It survives quitting |
| Keep talking | Just answer. The conversation ends after a few seconds of silence |

If it does not react to its name, press **Teach…** in the settings, under Listening, and say the name once.

## Which AI

| Choice | Uses | Billed to |
|---|---|---|
| Claude | [Claude Code](https://code.claude.com) | Your Claude account |
| ChatGPT | [Codex](https://github.com/openai/codex) | Your ChatGPT account |
| Local | [Ollama](https://ollama.com) through Codex | Nobody, but it needs a capable computer |
| Other | A service of your own through Codex: any address that speaks OpenAI's "Responses", such as LM Studio on your computer or OpenRouter | Whoever runs it |

Claude and ChatGPT are command-line agents with their own login, so Eris never sees those passwords. For **Other** you enter the address, the model and, if it needs one, a key in the settings under **AI**. The key is kept in your Mac's keychain, or sealed by Windows, and goes only to that address. Without encryption (`http://`), only addresses on your computer or home network are accepted.

You can change the AI in the middle of a conversation: Eris passes on what was said, up to the first private thing. Under **AI** you can also set:

- **Auto**, for Claude: a small model for easy questions, the usual one for most, the largest for hard ones. It answers faster and uses less of your plan.
- **If it can't answer**: another AI can stand in, for example when your plan is used up. Eris asks first, because your words then go to another company. A model on your own computer needs no OK.
- **Coding, Research, Writing**: give each kind of work to the AI that does it best. Or say "ask ChatGPT what it thinks" at any time.
- **Keep private things here**: if a model on your computer is ready, it answers what is private. On a Mac with macOS 26 and Apple Intelligence, Apple's own model answers simple questions about your private notes.
- **Compare your AIs**: the same six short questions to each, with the result, the time and the tokens. The usage per AI is shown there too, with an estimated cost for those that charge by use.

A long conversation goes on in a fresh connection with a short summary, which saves tokens. In Eco and Balanced mode, Eris asks before one request uses very many.

## Safety and privacy

Eris can run commands on your computer, so treat it like someone sitting at your keyboard.

The app itself checks every action before it happens, whichever AI you use:

- Things known to be harmless, such as opening an app or changing the volume, just happen.
- Things known to be risky, such as deleting, sending, installing or changing settings, wait for you. The orb turns red and shows the command. Hold ⌥, or Ctrl on Windows, to allow it, or press **Allow** in the command centre. Saying "yes" is not enough. After ten minutes without an answer, it is refused.
- Every action has a level, shown with the question and in **Activity**: 0 public information, 1 everyday (opening an app, volume), 2 files, 3 personal (calendar, email, what apps show), 4 serious (deleting, installing, sending, settings).
- Four things can be allowed for longer, in the command centre: changing files in one folder, opening one site after your files were read, controlling one app after pages or files were read, and running one exact command. Choose this conversation, 24 hours, or until you take it back. The list is in the settings under **Privacy** and in the map under **Memory**, each with a **Take back** button. Level 4 is asked every time. After reading your calendar or email, changing files is asked again too.
- Once Eris has read your files or looked at a window, nothing may carry that out unseen: opening a page, typing into an app or showing a page it made waits for your OK. This holds until a new conversation begins, and in every saved one you reopen. Home pages, web searches, sites you name yourself and sites you already allowed in that conversation need no OK. Older files in Eris's own folder count as yours too. What it reads still goes to the AI you chose.
- On a Mac, every other command runs in a box enforced by macOS. Nothing is allowed there unless it is on a list. It can read ordinary files, but not your `Library`, hidden folders or common places for passwords, apart from the folders of a few developer tools. It can write only in `~/Eris/workspace`, `~/Eris/reports` and temporary folders. It cannot use the internet, control or open other apps, use the clipboard or press keys. It can reach servers on your own Mac, so that a website you are building can be tried. If it needs more, you are asked.
- A script for other Mac apps runs without asking only if every word in it is known to be harmless.
- Each time it opens, Eris tries whether the box really holds. If it does not, for example after an update of the system, every command that needs it waits for your OK.
- On Windows, commands the app does not fully understand wait for your OK, or run in a box of Windows' own (an AppContainer) if it holds on your PC. There they reach only Eris's own folders, Windows and installed programs, and no network. After Eris has read web pages, your files, calendar or email, they always wait for you. There they cannot move or delete files either, and Python or other programs installed only for your account do not start; then you are asked. This box is new: it holds on GitHub's Windows servers, and has not been tried on an ordinary PC yet.
- Once a request has read web pages, more things wait for you, in case a page tries to give Eris orders.

This is a strong net, not a perfect one. Eris can still click and type in most apps without asking, and can edit ordinary files; edits can be undone under **Activity**, also after a restart. For that, what a file held before is kept on your computer, readable only by your user account, until the action leaves the list; 100 MB at most, oldest first. Files that look like they hold passwords or keys, files over 10 MB and private sessions are not kept: those can be undone only until you quit. See [Guard.swift](Sources/Guard.swift) and [guard.py](windows/guard.py).

ChatGPT and local models run without tools of their own. They can only ask the app to run a command or change a file, and the app refuses to start if Codex does not confirm that. Two differences remain:

- Claude also has its own automatic safety check for each action. ChatGPT and local models have only the app's.
- Eris cannot check the web pages that ChatGPT opens while searching.

- **⌃⌘⎋** (Control, Command, Escape), or **Ctrl+Alt+Esc** on Windows, stops everything, in whichever app you are. So does **Stop Everything** in the menu bar, or saying "stop everything". It ends every request and the commands it is running, and says no to anything that waits for your OK. What was already done stays done. On a Mac this includes commands that detached themselves; on Windows such a command can go on. A server you asked for ends too.
- **Activity** lists the last 300 actions and what you said to start them. The list stays on your computer, and you can clear it. Passwords, keys and card numbers are hidden in it. That goes by how they look or by a word such as "password" before them, so a password alone in a sentence is not recognised.
- A **private session** is a new conversation that Eris does not write down: not in the saved conversations, the notes, the activity, the usage or the log, and Claude Code keeps no copy either. It ends when you switch it off or quit, and so do its timers and the work it still has running. Files you ask for stay, and your AI's service still gets what you say.
- A **connection** does nothing until you have approved its exact address or command, and each of its tools is off until you switch it on. If the server changes a tool, that tool is off again. Eris asks before each use and shows all that is sent; only for tools that plainly just look something up can you allow it for longer. What a service answers goes to your AI, marked as information and never as an order. Keys are in your keychain, or sealed by Windows, and a key for an address goes only there. Programs run in a box: they see a folder of their own and the one you name, but while one runs, other programs of yours can read its key. Services that need a sign-in with the browser, and addresses without https other than your own computer, don't work.
- An **extension** can only bring skills and connections, and has to name every program, site and folder that these use; Eris refuses it otherwise. Your OK covers exactly the text you saw, and an update needs a new one. Eris downloads no extensions. Their files are in the folder `extensions`, beside the memory.
- A **skill** can only do what Eris can do anyway, and cannot give itself permissions. Approving it allows the steps you saw. Deleting, replacing files, sending, paying, installing and changing settings are still asked each time, and so is a command into which something was filled. If a skill changes, it needs your approval again. An imported one does nothing until you have approved it. If a skill needs your OK while you are away, it waits. A private session starts no skill by itself and saves none. For **Suggest skills**, Eris keeps a fingerprint of the words of your requests; switch it off in the **Skills** window. Skills are stored unencrypted in `forge.db`, beside the memory.
- **Excluded apps** are not looked at, read or controlled, even if you ask. Opening them still works. The check goes by the app's name and by which app is in front, so it is a strong net and not a wall.
- Under **Privacy** you also choose how long conversations and activity are kept: a week, a month, 3 months or no limit, which is the normal setting. Deleting a conversation also deletes the copy that Claude Code keeps. For conversations from before version 1.2.3 Eris does not know which copy that is; Claude Code removes those itself, normally after 30 days.
- Eris ignores your own Claude Code settings, including any rules that deny commands. Codex still reads your global `AGENTS.md`, your `model_instructions_file` and your own model providers.
- Eris can keep an index of folders you choose, so that it finds your files by what they say. It is off until you say "index my Documents folder" or add one under **Privacy**. The index stays in one file on your computer, leaves out hidden files, app folders and links, and keeps a file with a password in it by its name only. "Delete the file index" removes it at once.
- The last 200 conversations are saved on your computer: in `~/Library/Application Support/Eris/conversations` on a Mac, readable only by your user account, and in `%LOCALAPPDATA%\Eris\conversations` on Windows. After two quiet hours, your next request starts a new one. Switch saving off with **Save conversations** in the settings under **Privacy**; what is already saved stays until you delete it. When you reopen one, its last few messages go to your AI with your next request.
- For bug reports, Eris keeps a short log in `~/Library/Application Support/Eris/log.jsonl` on a Mac and `%LOCALAPPDATA%\Eris\log.jsonl` on Windows. It holds times, durations and kinds of problems, but no requests, answers, file names or passwords. It is not sent anywhere. **Copy diagnostics** adds its last lines, and the last error messages, which can name a file: read them before you share them.
- With Claude, reading your calendar and email is off until you switch it on. Without that, Eris needs your OK to look into those apps. This works only with Claude. The events, senders, subjects and messages Eris looks up are sent to Claude, and Claude Code keeps them with the conversation on your computer. For the rest of that conversation, also when you reopen it, opening web pages, changing files and controlling most apps need your OK, so that a message cannot trick Eris. It can still search the web.
- What it remembers is stored in a database on your computer, `memory.db` in `~/Library/Application Support/Eris` or `%LOCALAPPDATA%\Eris`. Private notes in it are encrypted. The key is in your Mac's keychain; on Windows, Windows keeps it for your account. Other programs that run under your account could still ask for it. The other notes are not encrypted. Up to version 1.2.4, notes were text files in `~/Eris/memory`. They are copied into the database at the first start and stay as they are, so a note that you make Eris forget is still in its old file until you delete that. Your AI needs your OK to read those files. Every note shows where it came from and how sure Eris is. Once your AI has read a page, a file, a message or a window in a conversation, notes in that conversation wait for your OK, unless they only repeat what you said yourself. Notes that fit a request, and a list of up to 60 note names, are sent to your AI. A private note is different: an AI on the internet hears only that there is one, not its name or what it says, and needs your OK each time to read it. A model that runs on your own computer may read it without asking. This protects the note, not the conversation: what you tell an AI on the internet has reached it already, and saved conversations are not encrypted. The file that **Export…** makes is not encrypted either, so private notes are only in it if you choose that. Import only files that you trust. Turn this off with **Remember things** in the settings.
- With the wake word on, the microphone stays on. Listening for the name happens only on your computer.
- When you ask it to look at something, one picture of the front window goes to the AI you use, Claude or ChatGPT. A local model gets only the text in it, which your computer reads itself, so nothing leaves it. Eris does not save it, but Claude Code keeps it with the conversation on your computer. It refuses the common password managers and windows with "password" in their title, but it cannot notice a password shown on an ordinary page. An AI service of your own also gets only the text; it goes to wherever that service runs. On a Mac, macOS asks for Screen Recording permission the first time.
- What you ask is sent to the AI you chose, which may keep a record. Claude Code also saves conversations on your computer.
- Eris checks only whether the talk key is held on its own. It never records what you type. See [HoldKey.swift](Sources/HoldKey.swift) and [holdkey.py](windows/holdkey.py).
- The installers check each download against a checksum: the app against the one GitHub recorded when it was uploaded, and the voice and every Python package against those in this repository. That stops damaged or swapped files, but not someone who has taken over this GitHub account. Only signed releases would, and those need a paid certificate.
- macOS remembers the microphone permission by Eris's name, not by a paid Apple certificate. Malicious software already on your Mac could copy that name to use the permission.
- Looking for updates shows GitHub your internet address and that you use Eris, but nothing about your requests. Switch it off with **Look for updates** in the settings.
- With Bluetooth headphones, an open microphone can lower the sound quality of your music.

## Build it yourself

```bash
./build.sh     # builds build/Eris.app and runs its self-check
./install.sh   # also sets up the voice and installs the app
```

This needs Apple's command line tools: `xcode-select --install`. There is no Xcode project: just Swift files in `Sources` and one Python file for the voice.

The Windows version is a separate Python app in [windows](windows). It shares only the voice with the Mac app. From a checkout, run `powershell -ExecutionPolicy Bypass -File windows\install.ps1`.

GitHub checks both versions after every change. [phrases.json](tests/phrases.json) holds sentences that both have to understand in the same way, and [safety.json](tests/safety.json) actions that both have to stop or let through. To publish a version, change [VERSION](VERSION) and push a tag such as `v1.1.0`: GitHub builds the Mac app, adds it to a release, installs it from there, and only then makes it the latest one. It also tries the Windows installer, but a failure there does not stop the release.

To add another AI, change [Provider.swift](Sources/Provider.swift) and [provider.py](windows/provider.py): how to run it, and how to read its output.

How to check it, where things are and how to add to it: [docs/DEVELOPING.md](docs/DEVELOPING.md). What a version for Linux would need: [docs/LINUX.md](docs/LINUX.md).

## Uninstall

Switch off **Start at login** if you use it, then run:

- **Mac**, in Terminal: `curl -fsSL https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/install.sh | bash -s remove`
- **Windows**, in PowerShell: `$env:ERIS_REMOVE = 1; irm https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/windows/install.ps1 | iex`

It shows exactly what it takes away, asks, and moves it to the Trash or the Recycle Bin. Your notes, conversations, skills and settings stay. To remove those too, write `remove everything` at the end on the Mac, or `$env:ERIS_REMOVE = 'everything'` on Windows.

Your reports, and note files from version 1.2.4 or older, stay in the `Eris` folder in your home folder. On the Mac, the keys for private notes and connections stay in your keychain. Claude Code keeps its own copies of conversations, normally for 30 days.

## Licence

MIT. The installers also download the [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) voice model (Apache 2.0) and Python packages with their own licences, including espeak-ng (GPL). On Windows they also download [Whisper](https://huggingface.co/Systran/faster-whisper-base.en) (MIT) and Qt (LGPL).

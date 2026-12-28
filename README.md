# Eris

A voice assistant for Mac and Windows that does things instead of just talking about them. Say its name, and a glowing orb appears, listens, answers out loud, and gets on with the job: opening apps, working with files, searching the web, writing research reports.

![Eris answers a question about tomorrow, then asks before it deletes files](docs/demo.gif)

*The Mac app's own interface, with an invented conversation.*

- **Your AI.** Works with Claude, ChatGPT, or a model running on your own computer.
- **Your name for it.** It asks what you want to call it the first time it opens.
- **Talks like a person.** A natural British voice that runs on your computer, with four to choose from. English only for now.
- **Remembers.** Tell it something once, and it keeps a linked note on your computer. The command centre draws them as a map.
- **Quick.** Everyday commands such as volume, play, pause, opening apps and timers usually happen at once, without the AI or the internet. When it isn't sure what you mean, the AI takes over.
- **Multitasks.** Long jobs move to the background, and it tells you when they are done.

## Install

### Mac

```bash
curl -fsSL https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/install.sh | bash
```

You need a Mac with Apple silicon and macOS 15 or later. The installer downloads the latest release and about 400 MB for the voice, and puts Eris in `~/Applications`. The voice uses about 1 GB of memory while in use and unloads after ten quiet minutes. At every start and once a day, Eris asks GitHub whether there is a newer release, and shows **Update** at the top of its window if so. The same command also updates it. The app is not signed with an Apple certificate, which is why there is no ready-made download to double-click.

### Windows (preview)

The Windows version can do what the Mac version can, but nobody has used it on a real PC yet, so expect rough edges. Please [report](https://github.com/x4ynul/Eris-AI-voice-assistant/issues) what breaks. Three things differ:

- Windows has no box to run unknown commands in, so Eris asks for your OK more often.
- Talking over it is off at first. Switch on **Talk over it** in the settings, under Listening, if you use headphones. With speakers it can hear itself.
- Calendar and email come from the classic Outlook app. The new Outlook does not let other programs look in.

In PowerShell:

```powershell
irm https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/windows/install.ps1 | iex
```

You need 64-bit Windows 10 (1809) or later on an Intel or AMD processor. The installer downloads about 1 GB for the voice, speech recognition and Python, and adds Eris to the Start menu. It does not need administrator rights. Run the same command to update, or press **Update** at the top of the window when it appears. If something goes wrong, press **Copy diagnostics** under **Activity** and paste that into your report. If Eris does not start at all, attach `%LOCALAPPDATA%\Eris\eris.log`.

### First launch

When Eris opens, it asks for a name and which AI to use. If that AI still needs installing or signing in, press **Set up…** and it opens Terminal or PowerShell on the right command.

On a Mac, the next page asks for what macOS has to allow: the microphone, speech recognition and, if you want Eris to click, type, scroll, change the brightness or control music, Accessibility. Then it asks you to try it with "What time is it?", which works without the AI. Windows does not ask, but **Settings > Privacy & security > Microphone** must let desktop apps use it.

## Use

| To | Do this |
|---|---|
| Wake it by name | Switch on **Wake on "Eris"** at first launch or in the settings, then say any sentence with its name in it: "What's the weather like, Eris?" |
| Wake it by keyboard | Hold either Option (⌥) key, or Ctrl on Windows, for two seconds, then talk |
| Type instead | Open the command centre from the menu bar, or the notification area on Windows |
| Interrupt | Click the orb, press Escape in the command centre, or hold the key and say "be quiet". "Stop" ends everything, including background work. To end one task, say "cancel the research". With the wake word on, you can also talk over it (on Windows, switch on **Talk over it** first): say its name and your request, or just "stop". While it speaks, "stop" only ends the talking, and "stop everything" ends background work too. Other people who say "stop" or a name like Iris can interrupt it as well |
| Show it something (Claude) | "Look at this", "what's on my screen?", "explain this error". It gets one picture of the window in front. After that, more actions in the same conversation need your OK |
| Move the orb | Drag it. Its size, colour and position are also in the settings |
| Read instead of listen | Say "silent mode", or a phrase you choose in the settings, or switch it on at the top of the command centre. Answers appear as text at the top of the screen, and a small button stays on screen: click it to talk, drag it anywhere, right-click it to leave |
| Get its best work | Say "deep dive" in the request, or press **Deep dive** beside the text box before you ask. With Claude it uses the strongest model and helpers that work in parallel; with ChatGPT and local models it only thinks harder. It is slower and uses much more of your plan |
| Have it remember | Just say it: "my dog is called Rex", "the tax files are in Documents". See and delete notes under **Memory** at the top of the command centre |
| Ask about your day (Claude) | "What's on tomorrow?", "When is my dentist appointment?", "Any new email from Anna?" Switch this on first, in the settings under **AI**. It changes nothing without your OK. It uses the calendars in Apple's Calendar app and the inbox in Apple's Mail app, so add a Google or Microsoft account there. On Windows it uses the classic Outlook app |
| Go back to an earlier conversation | Press the list button above the conversation. You can search, reopen and delete saved conversations there |
| See what it uses | Open the settings and choose **AI**. With a Claude plan you see how much of your 5-hour and weekly limits is used |
| Start it with your computer | Switch on **Start at login** in the settings, under **Voice** |
| See what it did | Press **Activity** at the top of the command centre. Take back notes and file edits there, or copy error details for a bug report |
| Set a timer | "Set a pasta timer for ten minutes", "how long is left on the timer", "cancel the timer". Quitting Eris loses its timers |
| Keep talking | Just answer. The conversation ends after a few seconds of silence |

If it does not react to its name, press **Teach…** in the settings, under Listening, and say the name once.

## Which AI

| Choice | Uses | Billed to |
|---|---|---|
| Claude | [Claude Code](https://code.claude.com) | Your Claude account |
| ChatGPT | [Codex](https://github.com/openai/codex) | Your ChatGPT account |
| Local | [Ollama](https://ollama.com) through Codex | Nobody, but it needs a capable computer |

Each one is a separate command-line agent with its own login. Eris never sees your password or API key.

## Safety and privacy

Eris can run commands on your computer, so treat it like someone sitting at your keyboard.

On a Mac, the app itself checks every action before it happens, whichever AI you use. On Windows this holds for Claude:

- Things known to be harmless, such as opening an app or changing the volume, just happen.
- Things known to be risky, such as deleting, sending, installing or changing settings, wait for you. The orb turns red and shows the command. Hold ⌥, or Ctrl on Windows, to allow it, or press **Allow** in the command centre. Saying "yes" is not enough. After ten minutes without an answer, it is refused.
- On a Mac, every other command runs in a box enforced by macOS. It can read most files, but it can write only in `~/Eris/workspace`, `~/Eris/reports` and temporary folders. It cannot use the internet, control other apps or open common places for passwords. If it needs more, you are asked.
- Windows has no such box. There, every command the app does not fully understand waits for your OK.
- Once a request has read web pages, more things wait for you, in case a page tries to give Eris orders.

This is a strong net, not a perfect one. Eris can still click and type in most apps without asking, and can edit ordinary files; edits can be undone under **Activity** until you quit Eris. See [Guard.swift](Sources/Guard.swift) and [guard.py](windows/guard.py).

ChatGPT and local models run without tools of their own on a Mac. They can only ask the app to run a command or change a file, and the app refuses to start if Codex does not confirm that. Two differences remain:

- Claude also has its own automatic safety check for each action. ChatGPT and local models have only the app's.
- Eris cannot check the web pages that ChatGPT opens while searching.

On Windows, ChatGPT and local models are only told to ask first. That is an instruction to the AI, not a hard lock.

- **Stop Everything** in the menu bar, or saying "stop everything", ends every request and the commands it is running on a Mac. What was already done stays done, and a command that deliberately detaches itself can go on inside its box.
- **Activity** lists the last 300 actions and what you said to start them. The list stays on your computer, and you can clear it.
- On Windows, ChatGPT or a local model can change files in your home folder without a check. Anything beyond that folder goes to Codex's reviewer.
- Eris ignores your own Claude Code settings, including any rules that deny commands. On a Mac, Codex still reads your global `AGENTS.md`, your `model_instructions_file` and your own model providers.
- The last 200 conversations are saved on your computer: in `~/Library/Application Support/Eris/conversations` on a Mac, readable only by your user account, and in `%LOCALAPPDATA%\Eris\conversations` on Windows. After two quiet hours, your next request starts a new one. Switch saving off with **Save conversations** in the settings; what is already saved stays until you delete it. When you reopen one, its last few messages go to your AI with your next request.
- With Claude, reading your calendar and email is off until you switch it on. Without that, Eris needs your OK to look into those apps. This works only with Claude. The events, senders, subjects and messages Eris looks up are sent to Claude, and Claude Code keeps them with the conversation on your computer. For the rest of that conversation, also when you reopen it, opening web pages, changing files and controlling most apps need your OK, so that a message cannot trick Eris. It can still search the web. It also saves nothing to its memory then, unless you ask it to.
- What it remembers is stored as plain text files in `~/Eris/memory`. Notes that fit a request, and a list of note names, are sent to your AI. Turn this off with **Remember things** in the settings.
- With the wake word on, the microphone stays on. Listening for the name happens only on your computer.
- When you ask it to look at something, one picture of the front window goes to Claude. Eris does not save it, but Claude Code keeps it with the conversation on your computer. It refuses the common password managers and windows with "password" in their title, but it cannot notice a password shown on an ordinary page. On a Mac, macOS asks for Screen Recording permission the first time.
- What you ask is sent to the AI you chose, which may keep a record. Claude Code also saves conversations on your computer, and so does Codex on Windows.
- Eris checks only whether the talk key is held on its own. It never records what you type. See [HoldKey.swift](Sources/HoldKey.swift) and [holdkey.py](windows/holdkey.py).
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

## Uninstall

Switch off **Start at login** if you use it, quit Eris, then delete:

- **Mac:** `~/Applications/Eris.app` and `~/Library/Application Support/Eris`. To remove its settings too, run `defaults delete app.eris.assistant`
- **Windows:** `%LOCALAPPDATA%\Eris`, and the Eris shortcut in the Start menu

Your reports and its memory stay in the `Eris` folder in your home folder.

## Licence

MIT. The installers also download the [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) voice model (Apache 2.0) and Python packages with their own licences, including espeak-ng (GPL). On Windows they also download [Whisper](https://huggingface.co/Systran/faster-whisper-base.en) (MIT) and Qt (LGPL).

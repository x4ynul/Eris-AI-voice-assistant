# Eris

A voice assistant for Mac and Windows that does things instead of just talking about them. Say its name, and a glowing orb appears, listens, answers out loud, and gets on with the job: opening apps, working with files, searching the web, writing research reports.

- **Your AI.** Works with Claude, ChatGPT, or a model running on your own computer.
- **Your name for it.** It asks what you want to call it the first time it opens.
- **Talks like a person.** A natural British voice that runs on your computer, with four to choose from. English only for now.
- **Remembers.** Tell it something once, and it keeps a linked note on your computer. The command centre draws them as a map.
- **Multitasks.** Long jobs move to the background, and it tells you when they are done.

## Install

### Mac

```bash
curl -fsSL https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/install.sh | bash
```

You need a Mac with Apple silicon and macOS 15 or later. The installer downloads about 400 MB for the voice, builds the app, and puts it in `~/Applications`. The voice uses about 1 GB of memory while in use and unloads after ten quiet minutes. Run the same command to update.

### Windows (experimental)

The Windows version has not been tested on a real PC yet. Please [report](https://github.com/x4ynul/Eris-AI-voice-assistant/issues) what breaks. In PowerShell:

```powershell
irm https://raw.githubusercontent.com/x4ynul/Eris-AI-voice-assistant/main/windows/install.ps1 | iex
```

You need 64-bit Windows 10 (1809) or later on an Intel or AMD processor. The installer downloads about 1 GB for the voice, speech recognition and Python, and adds Eris to the Start menu. It does not need administrator rights. Run the same command to update. If something goes wrong, attach `%LOCALAPPDATA%\Eris\eris.log` to your report.

### First launch

When Eris opens, it asks for a name and which AI to use. If that AI still needs installing or signing in, press **Set up…** and it opens Terminal or PowerShell on the right command.

macOS then asks for two permissions: the microphone and speech recognition. Windows does not ask, but **Settings > Privacy & security > Microphone** must let desktop apps use it.

## Use

| To | Do this |
|---|---|
| Wake it by name | Switch on **Wake on "Eris"** at first launch or in the settings, then say any sentence with its name in it: "What's the weather like, Eris?" |
| Wake it by keyboard | Hold either Option (⌥) key, or Ctrl on Windows, for two seconds, then talk |
| Type instead | Open the command centre from the menu bar, or the notification area on Windows |
| Interrupt | Click the orb, press Escape in the command centre, or hold the key and say "stop". To end background work, say "cancel that" or "cancel the research". It does not listen for its name while it is talking |
| Move the orb | Drag it. Its size, colour and position are also in the settings |
| Read instead of listen | Say "silent mode", or a phrase you choose in the settings, or switch it on at the top of the command centre. Answers appear as text at the top of the screen, and a small button stays on screen: click it to talk, drag it anywhere, right-click it to leave |
| Get its best work | Say "deep dive" in the request, or switch **Deep dive** on beside the text box for every request. With Claude it uses the strongest model and helpers that work in parallel; with ChatGPT and local models it only thinks harder. It is slower and uses much more of your plan |
| Have it remember | Just say it: "my dog is called Rex", "the tax files are in Documents". See and delete notes under **Memory** at the top of the command centre |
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

- Actions go through the AI's own automatic safety check. Eris is also told to ask before it deletes, sends or buys anything, but that is an instruction to the AI, not a hard lock.
- With ChatGPT or a local model, Eris can change files in your home folder without a check. Anything beyond that folder goes to Codex's reviewer.
- Eris ignores your own Claude Code and Codex settings, including any rules that deny commands.
- What it remembers is stored as plain text files in `~/Eris/memory`. Notes that fit a request, and a list of note names, are sent to your AI. Turn this off with **Remember things** in the settings.
- With the wake word on, the microphone stays on. Listening for the name happens only on your computer.
- What you ask is sent to the AI you chose, which may keep a record. Claude Code and Codex also save conversations on your computer.
- Eris checks only whether the talk key is held on its own. It never records what you type. See [HoldKey.swift](Sources/HoldKey.swift) and [holdkey.py](windows/holdkey.py).
- macOS remembers the microphone permission by Eris's name, not by a paid Apple certificate. Malicious software already on your Mac could copy that name to use the permission.
- With Bluetooth headphones, an open microphone can lower the sound quality of your music.

## Build it yourself

```bash
./build.sh     # builds build/Eris.app and runs its self-check
./install.sh   # also sets up the voice and installs the app
```

There is no Xcode project: just Swift files in `Sources` and one Python file for the voice.

The Windows version is a separate Python app in [windows](windows). It shares only the voice with the Mac app. From a checkout, run `powershell -ExecutionPolicy Bypass -File windows\install.ps1`.

To add another AI, change [Provider.swift](Sources/Provider.swift) and [provider.py](windows/provider.py): how to run it, and how to read its output.

## Uninstall

Quit Eris, then delete:

- **Mac:** `~/Applications/Eris.app` and `~/Library/Application Support/Eris`. To remove its settings too, run `defaults delete app.eris.assistant`
- **Windows:** `%LOCALAPPDATA%\Eris`, and the Eris shortcut in the Start menu

Your reports and its memory stay in the `Eris` folder in your home folder.

## Licence

MIT. The installers also download the [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) voice model (Apache 2.0) and Python packages with their own licences, including espeak-ng (GPL). On Windows they also download [Whisper](https://huggingface.co/Systran/faster-whisper-base.en) (MIT) and Qt (LGPL).

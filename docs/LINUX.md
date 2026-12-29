# Eris on Linux

There is no version for Linux, and none is planned. This is an assessment from reading the code of the Windows app, on 29 December 2026. **Nothing of it was tried on Linux.** What is a guess says so.

The Windows app would be the start: it is Python and PySide6, which exist for Linux. The Mac app is built on Apple's own parts and would not help.

## What should work with little change

These parts name nothing of Windows, or almost nothing. That they work is an expectation, not a result.

- Notes, recall, conversations, timeline, versions, skills' form and library, connections (MCP), extensions, permissions: `memory.py`, `recall.py`, `talks.py`, `timeline.py`, `versions.py`, `skill.py`, `forge.py`, `connections.py`, `mcp.py`, `extensions.py`, `permissions.py`.
- The understanding of sentences, held to the same cases as the other two.
- The window and its pages, drawn by Qt.
- Speech recognition (faster-whisper) and the voice (`voice/server.py`), if their packages exist for the computer's processor. `requirements.txt` was made for Windows and would have to be made again.
- Settings: `settings.py` already falls back to `~/.local/share/Eris` where `LOCALAPPDATA` is missing.

## What is missing

| Part | Today | On Linux |
|---|---|---|
| The rules for commands, `guard.py` | Know PowerShell and Windows paths | New rules for a Unix shell. `Guard.swift` has such rules for the Mac, which could be carried over, but programs and folders differ |
| The box, `box.py` | AppContainer | Something like bubblewrap or Landlock (a guess). Without a box that holds, every command would wait for the user |
| Running commands, `codex.py`, `worker.py`, `quick.py` | PowerShell | A shell |
| Windows, programs, what is in front: `win.py`, `infront.py`, `overview.py` | Windows' own functions | Different on X11 and Wayland. Wayland keeps apps from seeing each other's windows, so some of it may not be possible (a guess) |
| Reading and pressing buttons in other apps: `elements.py`, `touch.py` | UI Automation | AT-SPI, which not every app supports (a guess) |
| Selected text and the clipboard: `selected.py` | Windows' own functions | New. It has more calls to Windows than any other file |
| Holding a key, shortcut: `holdkey.py`, `reach.py` | A keyboard hook | On Wayland only through the desktop, if it offers that (a guess) |
| Pictures of the screen, the mark on it: `look.py`, `mark.py` | Windows' own functions | On Wayland the desktop asks the user (a guess) |
| Keys and private notes, `vault.py` | Sealed with DPAPI | The Secret Service, and an answer for computers without one |
| Calendar and email, `diary.py` | Outlook | Nothing comparable that every desktop has |
| Installer, updates, start at login: `install.ps1`, `updates.py` | PowerShell, the registry | New, for each kind of package that is offered |

## How large it is

The Windows app has about 29,600 lines, checks included. The files in the table that would be written anew or changed deeply have about 6,000 of them together. That is a fifth, but it holds the two parts where a mistake does harm: the rules for commands and the box.

An honest estimate, and a guess: a version that listens, speaks, remembers and answers, but asks before every command and leaves other apps alone, is a small project. One that does what the other two do is a large one, about the size of the Windows port itself, and has to be tested on more than one desktop.

## If somebody starts

1. Let `python windows/eris.py --self-check tests` run on Linux and write down what fails. That replaces the guesses above.
2. The rules and the box come before anything that runs commands. `tests/safety.json` holds the Mac and Windows to the same answers, and has to hold here too.
3. Leave out what the desktop doesn't allow, and say so in the app.

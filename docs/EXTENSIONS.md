# Making an extension for Eris

An extension brings [skills](../README.md#skills) and connections that you made to other people: a folder, or a zip file of it, with a file called `extension.json`. It is data, not a program that runs inside Eris. It can only ask for what Eris can do anyway.

You need no kit and no build. Write the folder, check it, zip it:

```bash
~/Applications/Eris.app/Contents/MacOS/Eris --check-extension my-extension
```

On Windows: `python windows\eris.py --check-extension my-extension` in a copy of this repository.

The check reads everything as Eris would, says what is wrong in one sentence, or prints what the user will see. It starts nothing and changes nothing. To try the extension, open the settings, find the **Extensions** card, press **From a file…** and choose the folder (on Windows its `extension.json`).

## The smallest one

```
tea/
  extension.json
  skills/tea.json
```

```json
{
  "format": "eris-extension",
  "id": "tea",
  "name": "Tea",
  "version": "1.0.0",
  "author": "Your name",
  "about": "Reminds you of your tea.",
  "needs": { "eris": "1.9.0" },
  "skills": ["skills/tea.json"]
}
```

```json
{
  "name": "Tea time",
  "phrases": ["tea time please"],
  "steps": [{ "do": "set a timer for 4 minutes" }, { "say": "I'll tell you when your tea is ready." }]
}
```

The skill has the form that **Export…** in the Skills window writes. So the easiest way to make one is to teach it to Eris, export it, and put the file in your folder.

## extension.json

Everything is read strictly. A word that isn't in these tables is refused, because it could be a permission with a typing mistake.

| Word | What it says |
|---|---|
| `format` | Always `eris-extension` |
| `id` | Small letters, digits and single hyphens, 40 at most. It never changes: a file with the same `id` is an update |
| `name`, `author`, `about` | For the user, one line each |
| `version` | Such as `1.0.0`. Raise it with every change |
| `needs` | `eris`: the oldest version of Eris it works with. `system`: `mac` or `windows`, if it works on one only. A skill with a command line always has to name it |
| `settings` | What only the user knows, 5 at most. See below |
| `permissions` | All that it uses. See below |
| `skills` | The files of its skills, 20 at most |
| `connections` | Servers that speak MCP, 5 at most |

### permissions

| Word | What has to be in it | What is refused |
|---|---|---|
| `programs` | The name of each program that a command line or a connection starts, also small ones such as `echo` | Paths, `*`, and programs that come along with the extension: a program has to be installed on the computer already |
| `hosts` | Each site by its full name, such as `api.example.com` | `*`, `*.example.com` |
| `folders` | Each folder that a skill moves files from or to or watches, or that a program may use, such as `~/Documents/Notes` | The whole home folder, the disk, hidden folders, and folders with settings |

What is used but not named is refused, and so is what is named but not used. A permission only says what the extension is about. It allows nothing by itself: a command line that would ask in Eris still asks.

Sites in a command line are found when they are written in full, with `https://`. An "Ask the AI" step is text for the AI; what the AI then does is checked as always.

### settings

```json
"settings": [{ "name": "vault", "question": "Which folder is your vault?", "kind": "folder", "value": "~/Documents/Obsidian" }]
```

`kind` is `folder` or `address`. `value` is a suggestion and can be left out. An address has to start with `https://`, unless it is on the same computer. Write `{{vault}}` wherever it belongs, in the permissions, the connections and the skills. In a command line, Eris puts it in quotes by itself, so don't add any.

Never ask for a password or a key in a setting. For keys, see below.

### connections

A program on the user's computer:

```json
{ "name": "Notes server", "program": "python3", "arguments": ["{{extension}}/server.py"], "folder": "{{notes}}", "network": false }
```

An address:

```json
{ "name": "Home Assistant", "address": "{{home}}/api/mcp", "key": "a long-lived access token, from your profile" }
```

| Word | What it says |
|---|---|
| `arguments` | One text each. `{{extension}}` is the folder in which Eris keeps your files. Any other file you name here has to be in one of your `folders`; the program can read it, and the user is told |
| `folder` | One folder of the user's that the program may read and write besides its own |
| `network` | `true` if the program needs the internet. It can then reach any address, and the user is told so |
| `key` | What kind of key the user has to enter, in words. The key itself is typed under the connection and kept by the system. It never belongs in your files |
| `keyName` | The variable in which a program gets the key, or the header for an address, if it isn't the usual one |

A program runs in a box that the system enforces. Each tool is off until the user has seen it, and then asks before each use until the user allows that one tool for longer. If its name, description or input changes, it is off again, and so are all tools when an update changes your other files. A server that asks for a sign-in in the browser doesn't work yet.

## Files

200 files and 10 MB at most. Names have letters without accents, digits, spaces and `. _ - + ( )`. No links, no `..`, and no two names that differ only in capital letters. Files that start with a dot are left out. A zip file may hold the folder itself or what is in it.

## What the user sees

Before anything is added, one page shows each skill step by step, each connection word for word, and all permissions. One OK approves exactly that text. An update shows what is new, changed and gone, and needs an OK as well. A skill that the user has changed stays as it is. Removing an extension takes its skills, connections and keys with it.

An older version doesn't replace a newer one. An extension can't take the place of a skill or a connection that is there already.

## Getting it into Eris

The extensions in [extensions/](../extensions) come along with Eris. [index.json](../extensions/index.json) lists them. Eris downloads no extension, and there is no store: what isn't in this folder, people add from a file.

To propose yours, open a pull request that adds its folder and its entry in `index.json`. `reviewed` is the date on which the reviewer went through that version. The reviewer, who isn't the author, checks that:

1. `--check-extension` finds nothing wrong, on each system it is for.
2. Each step does what `about` says, and nothing else. Texts for the AI hold no hidden wishes.
3. Each permission is needed, and none could be narrower.
4. No file holds a key, a name or a path of a person.
5. Programs are readable source code, short enough to be read whole, and bring nothing from elsewhere. Nothing is downloaded, also not by the program later.
6. It is your own work, or its licence allows this and is in the folder.
7. It was added, tried, updated and removed once on a real computer.

Every new version goes through the same review. An extension that turns out to be harmful is taken out of the next version of Eris; what people have installed stays until they remove it, so say it in the release notes.

"""The AI behind the assistant. Each one is a command-line agent that brings its own login, tools and safety checks.

To add another: add it to PROVIDERS, say how to run it in arguments(), and turn its output into events in parse().
Events are tuples: ("session", id), ("delta", a few more words of a reply), ("text", a complete reply), ("tool", what it is doing), ("done", error or None).
"""
import json, os, re, shutil, subprocess, sys
from pathlib import Path
import settings

PROVIDERS = {
    "claude": ("Claude", "Uses your Claude account through Claude Code"),
    "chatgpt": ("ChatGPT", "Uses your ChatGPT account through Codex"),
    "local": ("Local", "Runs a model on this PC with Ollama and Codex"),
}
HIDDEN = getattr(subprocess, "CREATE_NO_WINDOW", 0)  # no console windows flashing up


def title(provider):
    return PROVIDERS[provider][0]


def search_path():
    paths = [str(Path.home() / ".local" / "bin")]
    if sys.platform == "win32":
        # Installers change the PATH in the registry, which a running app does not see.
        import winreg
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment") as key:
                paths.append(os.path.expandvars(winreg.QueryValueEx(key, "Path")[0]))
        except OSError:
            pass
    return os.pathsep.join([*paths, os.environ.get("PATH", "")])


def find(command):
    # Only a real .exe: arguments cannot be passed safely through the .cmd files that npm installs.
    return shutil.which(command + (".exe" if sys.platform == "win32" else ""), path=search_path())


def missing_step(provider):
    """The PowerShell command the user still has to run, or None when ready. Slow: call it off the main thread."""
    command = "claude" if provider == "claude" else "codex"
    exe = find(command)
    if not exe:
        return f"irm https://{'claude.ai' if provider == 'claude' else 'chatgpt.com/codex'}/install.ps1 | iex"
    if provider == "local":
        ollama = find("ollama")
        if not ollama:
            return "Start-Process https://ollama.com/download"
        models = _output([ollama, "list"])
        if models is None:
            return "ollama serve"
        model = settings.get("localModel")
        # It goes into a command, so only a plain name will do.
        if not re.fullmatch(r"[A-Za-z0-9._:/-]+", model) or any(m.startswith((model + " ", model + ":latest ")) for m in models.splitlines()):
            return None
        return f"ollama pull {model}"
    status = ["auth", "status"] if provider == "claude" else ["login", "status"]
    try:
        code = subprocess.run([exe, *status], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL, creationflags=HIDDEN, timeout=30).returncode
    except (OSError, subprocess.TimeoutExpired):
        return None
    if code == 0:
        return None
    login = "claude auth login" if provider == "claude" else "codex login"
    return f"& '{exe.replace(chr(39), chr(39) * 2)}' {login.split(' ', 1)[1]}"


def _output(command):
    """What a command prints, or None if it fails."""
    try:
        done = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, creationflags=HIDDEN, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return done.stdout.decode("utf-8", "replace") if done.returncode == 0 else None


def stays_connected(provider):
    """Whether one process answers many requests."""
    return provider == "claude"


def message(provider, words):
    """How a request is written to the process."""
    if provider != "claude":
        return words.encode("utf-8")
    return json.dumps({"type": "user", "message": {"role": "user", "content": words}}).encode() + b"\n"


def resuming(provider, session):
    """Goes after arguments()."""
    if provider == "claude":
        return ["--resume", session] if session else []
    return ["resume", session, "-"] if session else ["-"]


def arguments(provider, persona, deep=False):
    """A deep dive uses the strongest model and the most thinking, whatever the settings say."""
    model, effort = settings.get(provider + "Model"), settings.get("effort")
    if deep:
        model, effort = ("opus", "xhigh") if provider == "claude" else (model, "high")
    if provider == "claude":
        return [
            "claude", "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
            "--model", model, "--effort", effort,
            # Skip plugins, hooks, skills and MCP servers: they would add tokens to every request.
            "--setting-sources", "", "--strict-mcp-config", "--disable-slash-commands",
            "--tools", "Bash,PowerShell,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch" + (",Task" if deep else ""),  # Task: helpers that work in parallel
            # Claude's safety check vets each action. Nobody is there to click a prompt, so those are denied.
            "--permission-mode", "auto", "--permission-prompts", "none",
            # Snapshot off, or a new name would be ignored until the next conversation.
            "--system-prompt", persona, "--system-prompt-snapshot", "off",
        ]
    return [
        "codex", "exec", "--json", "--skip-git-repo-check", "--ignore-user-config",
        # Sandboxed to the home folder; anything beyond that goes to Codex's automatic reviewer.
        "--approve-for-me",
        "-c", f"model_reasoning_effort={effort}", "-c", 'web_search="live"',
        # A JSON string is also a valid TOML string.
        "-c", f"developer_instructions={json.dumps(persona, ensure_ascii=False)}",
        *(["-m", model] if model else []),
        *(["--oss", "--local-provider", "ollama"] if provider == "local" else []),
    ]


def parse(provider, line):
    try:
        data = json.loads(line)
    except ValueError:
        return []
    if not isinstance(data, dict):
        return []
    return (_parse_claude if provider == "claude" else _parse_codex)(data, provider)


def _plain(reason, provider):
    """Errors are read aloud, so no codes or JSON."""
    name = title(provider)
    if "529" in reason or "overloaded" in reason.lower():
        return f"{name} is overloaded right now. Try again in a minute."
    if any(sign in reason for sign in ("Connection", "ENOTFOUND", "ECONNREFUSED", "timed out")):
        return f"I couldn't reach {name}. Check the internet connection."
    if "{" in reason or "API Error" in reason or len(reason) > 200:
        return f"{name} had a problem and couldn't answer. Try again in a moment."
    return reason


def _sign_in(provider):
    return f"I need you to sign in to {title(provider)} first. Open my settings and choose Set up."


def _parse_claude(data, provider):
    kind = data.get("type")
    if kind == "system" and data.get("subtype") == "init":
        return [("session", data["session_id"])] if data.get("session_id") else []
    if kind == "system" and data.get("subtype") == "api_retry":
        return [("tool", "Trouble connecting. Trying again…")]
    if kind == "stream_event":
        words = ((data.get("event") or {}).get("delta") or {}).get("text")
        return [("delta", words)] if words and not data.get("parent_tool_use_id") else []
    if kind == "assistant":
        # API errors also arrive as assistant text; the result line reports them. Skip subagents too.
        if data.get("error") or data.get("parent_tool_use_id"):
            return []
        events = []
        for block in (data.get("message") or {}).get("content") or []:
            if block.get("type") == "text":
                events.append(("text", block.get("text", "")))
            elif block.get("type") == "tool_use":
                given = block.get("input") or {}
                detail = next((given[k] for k in ("description", "query", "url", "file_path") if given.get(k)), "Working on it")
                events.append(("tool", str(detail)))
        return events
    if kind == "result":
        if not data.get("is_error"):
            return [("done", None)]
        reason = data.get("result") or "Something went wrong."
        return [("done", _sign_in(provider) if "Not logged in" in reason else _plain(reason, provider))]
    return []


def _parse_codex(data, provider):
    kind, item = data.get("type"), data.get("item") or {}
    if kind == "thread.started":
        return [("session", data["thread_id"])] if data.get("thread_id") else []
    if kind == "item.completed" and item.get("type") == "agent_message":
        return [("text", item.get("text", ""))]
    if kind == "item.started":
        doing = {"command_execution": "Running a command", "web_search": "Searching the web",
                 "file_change": "Editing files"}.get(item.get("type"))
        return [("tool", doing)] if doing else []
    if kind == "turn.completed":
        return [("done", None)]
    if kind in ("error", "turn.failed"):
        reason = (data.get("error") or {}).get("message") or data.get("message") or "Something went wrong."
        if "401" in reason:
            return [("done", _sign_in(provider))]  # it would retry for 20 seconds
        return [("done", _plain(reason, provider))] if kind == "turn.failed" else []
    return []

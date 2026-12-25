"""The AI behind the assistant. Each one is a command-line agent that brings its own login, tools and safety checks.

To add another: add it to PROVIDERS, say how to run it in arguments(), and turn its output into events in parse().
Events are tuples: ("session", id), ("text", words), ("tool", what it is doing), ("done", error or None).
"""
import json, os, shutil, subprocess, sys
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
        return None if find("ollama") else "Start-Process https://ollama.com/download"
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


def arguments(provider, persona, session):
    model, effort = settings.get(provider + "Model"), settings.get("effort")
    if provider == "claude":
        return [
            "claude", "-p", "--output-format", "stream-json", "--verbose",
            "--model", model, "--effort", effort,
            # Skip plugins, hooks, skills and MCP servers: they would add tokens to every request.
            "--setting-sources", "", "--strict-mcp-config", "--disable-slash-commands",
            "--tools", "Bash,PowerShell,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch",
            # Claude's safety check vets each action. Nobody is there to click a prompt, so those are denied.
            "--permission-mode", "auto", "--permission-prompts", "none",
            # Snapshot off, or a new name would be ignored until the next conversation.
            "--system-prompt", persona, "--system-prompt-snapshot", "off",
            *(["--resume", session] if session else []),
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
        *(["resume", session, "-"] if session else ["-"]),
    ]


def parse(provider, line):
    try:
        data = json.loads(line)
    except ValueError:
        return []
    if not isinstance(data, dict):
        return []
    return (_parse_claude if provider == "claude" else _parse_codex)(data, provider)


def _sign_in(provider):
    return f"I need you to sign in to {title(provider)} first. Open my settings and choose Set up."


def _parse_claude(data, provider):
    kind = data.get("type")
    if kind == "system" and data.get("subtype") == "init":
        return [("session", data["session_id"])] if data.get("session_id") else []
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
        return [("done", _sign_in(provider) if "Not logged in" in reason else reason)]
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
        return [("done", reason)] if kind == "turn.failed" else []
    return []

"""The AI behind the assistant. Each one is a command-line agent that brings its own login.

To add another: add it to PROVIDERS, say how to run it in arguments(), and turn its output into events, as parse() does for Claude and
codex.py for the others. It must let the app decide about each action before it happens.
Events are tuples: ("session", id), ("delta", a few more words of a reply), ("text", a complete reply), ("tool", what it is doing), ("done", error or None),
("ready", None) once it has agreed to ask before every action, ("step", an action it wants to take), ("used", tokens) and ("plan", how much of the plan is used).
"""
import base64, json, os, re, shutil, subprocess, sys
from pathlib import Path
import guard, privacy, settings, usage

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


def version(provider):
    exe = find("claude" if provider == "claude" else "codex")
    return exe and (_output([exe, "--version"]) or "").strip()


def _output(command):
    """What a command prints, or None if it fails."""
    try:
        done = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, creationflags=HIDDEN, timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return done.stdout.decode("utf-8", "replace") if done.returncode == 0 else None


def message(words, picture=None):
    """How a request is written to Claude."""
    content = words if picture is None else [
        {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": base64.b64encode(picture).decode()}}, {"type": "text", "text": words}]
    return _line({"type": "user", "message": {"role": "user", "content": content}})


def _line(data):
    return json.dumps(data).encode() + b"\n"


# Asks Claude to check with the app before every action.
GUARD = _line({"type": "control_request", "request_id": "guard", "request": {
    "subtype": "initialize", "hooks": {"PreToolUse": [{"matcher": None, "hookCallbackIds": ["guard"], "timeout": 900}]}}})
TOO_OLD = "Claude Code is too old to ask before it acts. Update it: run claude update in PowerShell."


REFUSAL = "The user did not allow this. Do not try it another way. Say briefly that you left it."
UNSAVED = "--no-session-persistence"  # Claude Code then keeps no copy of the conversation, and can't resume it either


def answer(id, is_allowed, command=None, reason=REFUSAL):
    """is_allowed is None when the app has no objection, which leaves the decision to Claude's own safety check.
    command runs in place of the one it asked for."""
    output = None
    if command is not None:
        output = {"updatedInput": {"command": command}}
    elif is_allowed is not None:
        output = {"permissionDecision": "allow" if is_allowed else "deny", "permissionDecisionReason": "The user allowed this." if is_allowed else reason}
    return _line({"type": "control_response", "response": {"subtype": "success", "request_id": id, "response":
                  {"hookSpecificOutput": {"hookEventName": "PreToolUse", **output}} if output else {}}})


def resuming(provider, session):
    """Goes after arguments(). Codex always starts fresh; see codex.py."""
    return ["--resume", session] if provider == "claude" and session else []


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
            "--tools", "PowerShell,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch" + (",Task" if deep and settings.get("mode") != "eco" else ""),  # Task: helpers that work in parallel
            # Claude's safety check vets each action. Nobody is there to click a prompt, so those are denied.
            "--permission-mode", "auto", "--permission-prompts", "none", "--add-dir", str(guard.REPORTS),
            # Snapshot off, or a new name would be ignored until the next conversation.
            "--system-prompt", persona, "--system-prompt-snapshot", "off", *([] if privacy.keeps_talks() else [UNSAVED]),
        ]
    # Its own tools, and what the user added to Codex, are off: they would act without the app, and add tokens.
    off = [f"features.{name}=false" for name in (
        "shell_tool", "unified_exec", "apps", "plugins", "hooks", "memories", "goals", "browser_use", "browser_use_external", "computer_use",
        "in_app_browser", "image_generation", "tool_suggest", "skill_search")]
    quoted = lambda text: json.dumps(text, ensure_ascii=False)  # a JSON string is also a valid TOML string
    return ["codex", "app-server", *(part for setting in [
        *off, "notify=[]", "project_doc_max_bytes=0", "skills.include_instructions=false", "include_permissions_instructions=false", "include_apps_instructions=false",
        f'model_provider="{"ollama" if provider == "local" else "openai"}"', 'web_search="live"',
        f"model_reasoning_effort={quoted(effort)}", f"developer_instructions={quoted(persona)}", *([f"model={quoted(model)}"] if model else []),
    ] for part in ("-c", setting))]


def parse(line):
    """What a line from Claude means. codex.py does this for the others."""
    try:
        data = json.loads(line)
    except ValueError:
        return []
    if not isinstance(data, dict):
        return []
    return _parse_claude(data)


def explain(reason, provider):
    """Errors are read aloud, so no codes or JSON."""
    if "401" in reason and provider != "claude":
        return _sign_in(provider)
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


def _parse_claude(data):
    kind = data.get("type")
    if kind == "control_response":
        response = data.get("response") or {}
        if response.get("request_id") != "guard":
            return []
        return [("ready", None)] if response.get("subtype") == "success" else [("done", TOO_OLD)]
    if kind == "control_request":
        # Anything unexpected still gets an answer, or it would wait for ever; an unknown tool is held.
        request = data.get("request") or {}
        given = request.get("input") or {}
        return [("step", guard.Step(data.get("request_id") or "", str(given.get("tool_name") or request.get("subtype") or "something"), given.get("tool_input") or {}, str(given.get("cwd") or "")))]
    if kind == "rate_limit_event":
        return [("plan", usage.plan_in(data.get("rate_limit_info") or {}))]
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
        used = _used(data, ("input_tokens", "cache_creation_input_tokens", "output_tokens"))
        if not data.get("is_error"):
            return [*used, ("done", None)]
        reason = data.get("result") or "Something went wrong."
        return [*used, ("done", _sign_in("claude") if "Not logged in" in reason else explain(reason, "claude"))]
    return []


def _used(data, keys):
    """New tokens only: what is read again from the cache hardly counts."""
    counts = data.get("usage") or {}
    return [("used", max(0, sum(counts.get(key) or 0 for key in keys)))] if counts else []

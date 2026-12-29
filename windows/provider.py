"""The AI behind the assistant. Each one is a command-line agent that brings its own login.

To add another: add it to PROVIDERS, say how to run it in arguments(), and turn its output into events, as parse() does for Claude and
codex.py for the others. It must let the app decide about each action before it happens.
Events are tuples: ("session", id), ("delta", a few more words of a reply), ("text", a complete reply), ("tool", what it is doing), ("trouble", why the end that follows is a failure), ("done", error or None),
("ready", None) once it has agreed to ask before every action, ("step", an action it wants to take), ("used", tokens), ("cost", dollars; Claude counts it up over the whole connection),
("size", (new tokens of one answer of the AI, everything it had to read for it, the answer's id)); some answers come in parts with the same id, and ("plan", how much of the plan is used).
"""
import base64, json, os, re, shutil, subprocess, sys
from pathlib import Path
import guard, health, privacy, routing, service, settings, usage

PROVIDERS = {
    "claude": ("Claude", "Uses your Claude account through Claude Code"),
    "chatgpt": ("ChatGPT", "Uses your ChatGPT account through Codex"),
    "local": ("Local", "Runs a model on this PC with Ollama and Codex"),
    "custom": ("Other", "Uses a service of your own through Codex, such as LM Studio"),
}
# What each can do. The rest of the app asks this, not which AI it is.
ACTS_ITSELF = {"claude"}  # brings its own tools, which ask first. For the others the app acts; see codex.py
RESUMES = {"claude"}  # can go on with a conversation from an earlier connection. The others get it as text
SEES_PICTURES = {"claude", "chatgpt"}
READS_DIARY = {"claude"}  # the calendar and email
HAS_HELPERS = {"claude"}  # that work side by side in a deep dive
REPORTS_PLAN = {"claude"}
HIDDEN = getattr(subprocess, "CREATE_NO_WINDOW", 0)  # no console windows flashing up


def stays_here(provider):
    """Whether it runs on this PC. Ollama also offers models that don't, and says so in their names."""
    return (provider == "local" or provider == "custom" and service.is_here()) and "cloud" not in settings.get(provider + "Model").lower()


def needs_internet(provider):
    return not (service.is_near() if provider == "custom" else stays_here(provider))


def is_set_up(provider):
    """Only the last one needs more than its program."""
    return provider in PROVIDERS and (provider != "custom" or bool(service.url()))


def company(provider):
    """Who gets to read what it is told. Kept with what was said, so that a new address isn't taken for the old one."""
    if provider == "custom":
        return f"custom {service.host()}" + (" cloud" if service.is_here() and not stays_here(provider) else "")
    return "Ollama cloud" if provider == "local" and not stays_here(provider) else provider


def title(provider):
    return service.title() if provider == "custom" else PROVIDERS[provider][0]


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


def missing(provider):
    """(what is wrong, the PowerShell command the user still has to run), or None when ready. Slow: call it off the main thread."""
    command = "claude" if provider == "claude" else "codex"
    exe = find(command)
    if not exe:
        return "missing", f"irm https://{'claude.ai' if provider == 'claude' else 'chatgpt.com/codex'}/install.ps1 | iex"
    if provider == "local":
        ollama = find("ollama")
        if not ollama:
            return "missing", "Start-Process https://ollama.com/download"
        models = _output([ollama, "list"])
        if models is None:
            return "unreachable", "ollama serve"
        model = settings.get("localModel")
        # It goes into a command, so only a plain name will do.
        if not re.fullmatch(r"[A-Za-z0-9._:/-]+", model) or any(m.startswith((model + " ", model + ":latest ")) for m in models.splitlines()):
            return None
        return "no_model", f"ollama pull {model}"
    if provider == "custom":
        return service.missing()
    status = ["auth", "status"] if provider == "claude" else ["login", "status"]
    try:
        code = subprocess.run([exe, *status], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL, creationflags=HIDDEN, timeout=30).returncode
    except (OSError, subprocess.TimeoutExpired):
        return None
    if code == 0:
        return None
    login = "claude auth login" if provider == "claude" else "codex login"
    return "signed_out", f"& '{exe.replace(chr(39), chr(39) * 2)}' {login.split(' ', 1)[1]}"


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


def use(model):
    """Another model for what follows, without a new connection."""
    return _line({"type": "control_request", "request_id": "model", "request": {"subtype": "set_model", "model": model}})


def _line(data):
    return json.dumps(data).encode() + b"\n"


# Asks Claude to check with the app before every action.
GUARD = _line({"type": "control_request", "request_id": "guard", "request": {
    "subtype": "initialize", "hooks": {"PreToolUse": [{"matcher": None, "hookCallbackIds": ["guard"], "timeout": 900}]}}})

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
    return ["--resume", session] if provider in RESUMES and session else []


def arguments(provider, persona, deep=False, model=None, tools=None):
    """A deep dive uses the strongest model and the most thinking, whatever the settings say. tools are all it gets."""
    model, effort = settings.get(provider + "Model") if model is None else model, settings.get("effort")
    if deep:
        model, effort = ("opus", "xhigh") if provider == "claude" else (model, "high")
    if provider == "claude":
        model = routing.CLAUDE[routing.NORMAL] if model == "auto" else model
        return [
            "claude", "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
            "--model", model, "--effort", effort,
            # Skip plugins, hooks, skills and MCP servers: they would add tokens to every request.
            "--setting-sources", "", "--strict-mcp-config", "--disable-slash-commands",
            "--tools", ",".join(sorted(tools)) if tools is not None else "PowerShell,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch" + (",Task" if deep and settings.get("mode") != "eco" else ""),  # Task: helpers that work in parallel
            # Claude's safety check vets each action. Nobody is there to click a prompt, so those are denied.
            "--permission-mode", "auto", "--permission-prompts", "none", "--add-dir", str(guard.REPORTS),
            # Snapshot off, or a new name would be ignored until the next conversation.
            "--system-prompt", persona, "--system-prompt-snapshot", "off", *([] if privacy.keeps_talks() else [UNSAVED]),
        ]
    # Its own tools, and what the user added to Codex, are off: they would act without the app, and add tokens.
    off = [f"features.{name}=false" for name in (
        "shell_tool", "unified_exec", "apps", "plugins", "hooks", "memories", "goals", "browser_use", "browser_use_external", "computer_use",
        "in_app_browser", "image_generation", "tool_suggest", "skill_search", "multi_agent", "view_image")]
    quoted = lambda text: json.dumps(text, ensure_ascii=False)  # a JSON string is also a valid TOML string
    if provider == "custom":  # without an address nothing may go anywhere else
        key = f", env_key={quoted(service.key_name())}" if service.key() else ""
        off.append(f'model_providers.eris={{name="Eris", base_url={quoted(service.url() or "http://127.0.0.1:1/v1")}{key}, wire_api="responses", request_max_retries=1, stream_max_retries=2}}')
    origin = {"local": "ollama", "custom": "eris"}.get(provider, "openai")
    return ["codex", "app-server", *(part for setting in [
        *off, "notify=[]", "project_doc_max_bytes=0", "skills.include_instructions=false", "include_permissions_instructions=false", "include_apps_instructions=false",
        f'model_provider="{origin}"', f'web_search="{"disabled" if provider == "custom" or tools is not None and "WebSearch" not in tools else "live"}"',  # few other services know that tool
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


def _parse_claude(data):
    kind = data.get("type")
    if kind == "control_response":
        response = data.get("response") or {}
        if response.get("request_id") != "guard":
            return []
        return [("ready", None)] if response.get("subtype") == "success" else health.failure("claude", trouble="outdated")
    if kind == "control_request":
        # Anything unexpected still gets an answer, or it would wait for ever; an unknown tool is held.
        request = data.get("request") or {}
        given = request.get("input") or {}
        return [("step", guard.Step(data.get("request_id") or "", str(given.get("tool_name") or request.get("subtype") or "something"), given.get("tool_input") or {}, str(given.get("cwd") or ""), use=str(given.get("tool_use_id") or "")))]
    if kind == "user":  # also from helpers
        content = (data.get("message") or {}).get("content")
        uses = [str(block.get("tool_use_id")) for block in content if isinstance(block, dict) and block.get("type") == "tool_result"] if isinstance(content, list) else []
        return [("finished", uses)] if uses else []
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
        message, is_helper = data.get("message") or {}, bool(data.get("parent_tool_use_id"))
        events = []
        if counts := message.get("usage") or {}:
            count = lambda key: counts.get(key) or 0
            new = count("input_tokens") + count("cache_creation_input_tokens")
            events = [("size", (new + count("output_tokens"), 0 if is_helper else new + count("cache_read_input_tokens"), message.get("id") or ""))]
        if data.get("error") or is_helper:
            return events
        for block in message.get("content") or []:
            if block.get("type") == "text":
                events.append(("text", block.get("text", "")))
            elif block.get("type") == "tool_use":
                given = block.get("input") or {}
                detail = next((given[k] for k in ("description", "query", "url", "file_path") if given.get(k)), "Working on it")
                events.append(("tool", str(detail)))
        return events
    if kind == "result":
        used = _used(data, ("input_tokens", "cache_creation_input_tokens", "output_tokens"))
        if isinstance(data.get("total_cost_usd"), (int, float)):
            used.append(("cost", data["total_cost_usd"]))
        if not data.get("is_error"):
            return [*used, ("done", None)]
        reason = data.get("result") or "Something went wrong."
        return [*used, *health.failure("claude", str(reason))]
    return []


def _used(data, keys):
    """New tokens only: what is read again from the cache hardly counts."""
    counts = data.get("usage") or {}
    return [("used", max(0, sum(counts.get(key) or 0 for key in keys)))] if counts else []

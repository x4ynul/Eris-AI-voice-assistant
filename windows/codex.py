"""The conversation with Codex, which runs ChatGPT and local models.

Codex starts without a place to work, so its own tools for commands and files fail. It gets the three in TOOLS instead, and
those are carried out by the app, after guard has decided. So there is no way around the app, only through it."""
import base64, json, os, subprocess, sys, tempfile, threading
from pathlib import Path
import guard, health, log, service, settings
import provider as ai

NOT_ALLOWED = "The user did not allow this. Do not try it another way. Say briefly that you left it."


def place():
    """Codex reads settings from the folder it starts in, and those can start programs. So not the workspace, where the AI may write."""
    return guard.FOLDER


def _tool(name, description, inputs, needs):
    return {"type": "function", "name": name, "description": description,
            "inputSchema": {"type": "object", "properties": {key: {"type": kind} for key, kind in inputs.items()}, "required": needs}}


TOOLS = [
    _tool("PowerShell", "Runs a command with Windows PowerShell 5.1, in the Eris\\workspace folder, and returns its output. Each one starts afresh. "
          "The timeout is in milliseconds: 120000 unless you set it, 600000 at most.",
          {"command": "string", "description": "string", "timeout": "integer"}, ["command"]),
    _tool("Write", "Creates a file, or replaces one.", {"file_path": "string", "content": "string"}, ["file_path", "content"]),
    _tool("Edit", "Replaces text that occurs exactly once in a file.", {"file_path": "string", "old_string": "string", "new_string": "string"},
          ["file_path", "old_string", "new_string"]),
]


def _line(data):
    return json.dumps(data).encode() + b"\n"


HELLO = _line({"id": "hello", "method": "initialize", "params": {"clientInfo": {"name": "eris", "version": "1"}, "capabilities": {"experimentalApi": True}}})


def result(id, text, worked):
    """What came of a step. Ids that were numbers must be numbers again."""
    return _line({"id": json.loads(id), "result": {"success": worked, "contentItems": [{"type": "inputText", "text": text}]}})


def _dict(value):
    return value if isinstance(value, dict) else {}


def _code(error):
    """Some kinds come with details, as the only key of an object."""
    info = _dict(error).get("codexErrorInfo")
    return next(iter(info), None) if isinstance(info, dict) else info


class Codex:
    def __init__(self, provider, model):
        self._provider, self._thread, self._servers, self._retries = provider, None, [], 0
        self._model = model or (settings.LOCAL_MODEL if provider == "local" else "")

    def request(self, message, picture=None):
        image = [{"type": "image", "url": "data:image/jpeg;base64," + base64.b64encode(picture).decode()}] if picture else []
        # An empty list of places here too, or this turn could get one back.
        return _line({"id": "turn", "method": "turn/start", "params": {"threadId": self._thread or "", "environments": [], "input": [*image, {"type": "text", "text": message}]}})

    def receive(self, line):
        """What a line means, as events, and what to write back, if anything."""
        try:
            data = json.loads(line)
        except ValueError:
            return [], None
        if not isinstance(data, dict):
            return [], None
        method, details = data.get("method"), _dict(data.get("params"))
        if not isinstance(method, str):
            return self._prepare(data)
        if data.get("id") is None:
            return self._events(method, details), None
        # Codex's own questions, such as whether it may run a command itself, all get a no.
        tool, given = details.get("tool"), _dict(details.get("arguments"))
        if method != "item/tool/call" or not isinstance(tool, str):
            return [], _line({"id": data["id"], "error": {"code": -32601, "message": "The app does not allow this."}})
        words = {key: value for key, value in given.items() if isinstance(value, str)}
        id = json.dumps(data["id"])
        if tool == "PowerShell" and not words.get("command"):
            return [], result(id, "Not run: give the command as text.", False)
        timeout = given.get("timeout")
        return [("tool", words.get("description") or ("Running a command" if tool == "PowerShell" else "Editing files")),
                ("step", guard.Step(id, tool, words, timeout=timeout if isinstance(timeout, int) else 0, use=id))], None

    def _prepare(self, data):
        """Reads which of the user's own tools Codex would load and which model is the usual one, then starts a conversation without those tools."""
        id, answer, refused = data.get("id"), data.get("result"), (health.failure(self._provider, trouble="outdated"), None)
        if not isinstance(answer, dict):
            reason = str(_dict(data.get("error")).get("message") or "")
            log.add("Codex refused")
            return (health.failure(self._provider, reason), None) if id == "turn" else refused
        if id == "hello":
            return [], _line({"method": "initialized"}) + _line({"id": "config", "method": "config/read", "params": {"includeLayers": False, "cwd": str(place())}})
        if id == "config":
            if not isinstance(answer.get("config"), dict):
                return refused
            self._servers = list(_dict(answer["config"].get("mcp_servers")))
            if not self._model and self._provider == "custom":
                return health.failure(self._provider, trouble="no_model"), None
            return [], self._start(self._model) if self._model else _line({"id": "models", "method": "model/list", "params": {}})
        if id == "models":
            usual = next((m.get("model") for m in answer.get("data") or [] if _dict(m).get("isDefault") is True), None)
            return ([], self._start(usual)) if usual else refused
        if id == "thread":
            # Only an answer that names no place to work proves that Codex has no hands of its own.
            started = _dict(answer.get("thread"))
            if not started.get("id") or started.get("environments") != []:
                return refused
            self._thread = started["id"]
            return [("ready", None)], None
        return [], None

    def _start(self, model):
        # Not saved and never resumed: a resumed conversation gets a place to work back.
        return _line({"id": "thread", "method": "thread/start", "params": {
            "model": model, "cwd": str(place()), "ephemeral": True, "environments": [], "dynamicTools": TOOLS,
            # In place of four pages about being a coding agent, sent with every request.
            "baseInstructions": "You are a voice assistant. Follow the developer's instructions.", "approvalPolicy": "untrusted",
            "sandbox": "read-only", "config": {"mcp_servers": {name: {"enabled": False} for name in self._servers}}}})

    def _events(self, method, details):
        item, is_own = _dict(details.get("item")), details.get("threadId") == self._thread  # and not of a helper
        kind = item.get("type")
        if method == "turn/started" and is_own:
            self._retries = 0
            return [("session", self._thread)]
        if method == "item/agentMessage/delta" and is_own:
            return [("delta", details["delta"])] if details.get("delta") else []
        if method == "item/completed" and kind == "agentMessage" and is_own:
            return [("text", item.get("text") or "")]
        if method == "item/started":
            if kind == "webSearch":
                return [("step", guard.Step("", "WebSearch", {"query": item.get("query") or ""})), ("tool", "Searching the web")]
            # It should have no way to do these. If it does, the lock has failed.
            if kind in ("commandExecution", "fileChange") or kind == "mcpToolCall" and item.get("server") != "codex":
                return health.failure(self._provider, trouble="unsafe")
        if method == "thread/tokenUsage/updated":
            # New tokens only: what is read again from the cache hardly counts.
            last = _dict(_dict(details.get("tokenUsage")).get("last"))
            count = lambda key: last.get(key) or 0
            new = max(0, count("inputTokens") - count("cachedInputTokens") + count("outputTokens"))
            cost = service.cost(count("inputTokens"), count("outputTokens")) if self._provider == "custom" else None
            return [("used", new), ("size", (new, count("inputTokens") if is_own else 0, "")), *([] if cost is None else [("cost", cost)])]
        if method == "error" and is_own:
            reason = str(_dict(details.get("error")).get("message") or "")
            trouble = health.sort(reason, _code(details.get("error")))
            if trouble in ("signed_out", "limit", "no_model"):
                return health.failure(self._provider, trouble=trouble)  # it would retry for 20 seconds
            if trouble == "unreachable":  # it would wait for the network for ever
                self._retries += 1
                if self._retries > (2 if ai.needs_internet(self._provider) else 0):
                    return health.failure(self._provider, trouble=trouble)
            return [("tool", "Trouble connecting. Trying again…")] if details.get("willRetry") is True else []
        if method == "turn/completed" and is_own:
            turn = _dict(details.get("turn"))
            if turn.get("status") == "completed":
                return [("done", None)]
            error = _dict(turn.get("error"))
            return health.failure(self._provider, str(error.get("message") or "Something went wrong."), _code(error))
        return []


# Carries out what the app has agreed to, for an AI that has no hands of its own.

MOST = 30_000  # of output, in bytes


def act(step, command=None, started=lambda process: None):
    """What came of it, and whether it worked. Takes as long as the step does. started gets a command's process, so that it can be stopped."""
    if step.tool == "PowerShell":
        return _run(command or step.input["command"], step.timeout, started)
    try:
        return _change(step), True
    except (OSError, ValueError) as problem:
        return str(problem), False


def _change(step):
    if not step.input.get("file_path"):
        raise ValueError("Give a file_path.")
    file = Path(guard.full(step.input["file_path"]))
    if step.tool == "Write":
        if "content" not in step.input:
            raise ValueError("Give the content.")
        file.parent.mkdir(parents=True, exist_ok=True)
        _save(file, step.input["content"])
        return "Written."
    if step.tool != "Edit":
        raise ValueError(f"There is no tool called {step.tool}.")
    old, new = step.input.get("old_string"), step.input.get("new_string")
    if not old or new is None:
        raise ValueError("Give old_string and new_string.")
    text = file.read_bytes().decode("utf-8")
    if "\r\n" in text:  # the AI writes lines the short way
        old, new = (part.replace("\r\n", "\n").replace("\n", "\r\n") for part in (old, new))
    if (count := text.count(old)) != 1:
        raise ValueError(f"Nothing changed: old_string occurs {count} times, not once.")
    _save(file, text.replace(old, new))
    return "Changed."


def _save(file, text):
    """In one step, so that a crash halfway can't lose the old one."""
    data = text.encode("utf-8")
    handle, draft = tempfile.mkstemp(dir=file.parent)
    try:
        with open(handle, "wb") as out:
            out.write(data)
        os.replace(draft, file)
    except OSError:
        Path(draft).unlink(missing_ok=True)
        raise


def _shell(command):
    """guard has read the command as PowerShell, so nothing else may get to interpret it, nor change what its names mean."""
    exe = os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), r"System32\WindowsPowerShell\v1.0\powershell.exe")
    return [exe, "-NoLogo", "-NoProfile", "-NonInteractive", "-Command",
            "$ProgressPreference = 'SilentlyContinue'; [Console]::OutputEncoding = [Text.Encoding]::UTF8\n" + command]


def _run(command, timeout, started):
    limit = min(max(timeout or 120_000, 1000), 600_000) / 1000
    try:
        os.makedirs(guard.WORKSPACE, exist_ok=True)
        process = subprocess.Popen(_shell(command), cwd=guard.WORKSPACE, env={**os.environ, "PATH": ai.search_path()}, stdin=subprocess.DEVNULL,
                                   stdout=subprocess.PIPE, stderr=subprocess.STDOUT, creationflags=ai.HIDDEN)
    except (OSError, ValueError):
        return "The command could not start. It may be too long.", False
    started(process)
    lock, head, tail, dropped = threading.Lock(), bytearray(), bytearray(), 0

    def read():
        nonlocal dropped
        while chunk := process.stdout.read1(65536):
            with lock:
                room = MOST // 2 - len(head)
                head.extend(chunk[:room])
                tail.extend(chunk[room:])
                extra = max(0, len(tail) - MOST // 2)
                del tail[:extra]
                dropped += extra
    reader = threading.Thread(target=read, daemon=True)
    reader.start()
    is_late = False
    try:
        process.wait(limit)
    except subprocess.TimeoutExpired:
        is_late = True
        end(process)
        process.wait()
    reader.join(2)  # an app that it opened can hold the output open, and stays open itself
    with lock:
        text = head.decode("utf-8", "replace") + (f"\n[… {dropped} bytes left out …]\n" if dropped else "") + tail.decode("utf-8", "replace")
    if is_late:
        text += f"\nStopped after {limit:.0f} seconds."
    elif process.returncode:
        text += f"\nExit code {process.returncode}"
    return text or "(No output)", not is_late and process.returncode == 0


def end(process):
    """Stops a program and everything it started."""
    if process.poll() is not None:
        return
    if sys.platform == "win32":  # terminate() would leave the commands it started running
        subprocess.run(["taskkill", "/T", "/F", "/PID", str(process.pid)], creationflags=ai.HIDDEN,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if process.poll() is None:
        process.terminate()


def check():
    """The lock: Codex starts without hands of its own, and only the app acts."""
    import time
    from unittest import mock
    codex = Codex("chatgpt", "")
    hear = lambda line: codex.receive(json.dumps(line))
    sent = lambda data: [json.loads(line) for line in data.splitlines()]
    assert sent(hear({"id": "hello", "result": {}})[1])[1]["method"] == "config/read"
    assert sent(hear({"id": "config", "result": {"config": {"mcp_servers": {"node repl": {}}}}})[1])[0]["method"] == "model/list"
    start = sent(hear({"id": "models", "result": {"data": [{"model": "a"}, {"model": "b", "isDefault": True}]}})[1])[0]["params"]
    wanted = {"environments": [], "config": {"mcp_servers": {"node repl": {"enabled": False}}}, "model": "b", "sandbox": "read-only", "approvalPolicy": "untrusted", "ephemeral": True}
    assert {key: start.get(key) for key in wanted} == wanted
    # Without proof that it has no hands, nothing starts.
    for thread in ({"id": "t"}, {"id": "t", "environments": None}, {"id": "t", "environments": [{"environmentId": "local"}]}):
        assert hear({"id": "thread", "result": {"thread": thread}})[0] == health.failure("chatgpt", trouble="outdated")
    with mock.patch.object(log, "add"):
        assert hear({"id": "thread", "error": {"message": "x"}})[0] == health.failure("chatgpt", trouble="outdated")
    assert hear({"id": "thread", "result": {"thread": {"id": "t", "environments": []}}})[0] == [("ready", None)]
    assert sent(codex.request("hi"))[0]["params"]["environments"] == []
    assert [part["type"] for part in sent(codex.request("hi", b"x"))[0]["params"]["input"]] == ["image", "text"]

    call = lambda id, tool, **given: hear({"method": "item/tool/call", "id": id, "params": {"threadId": "t", "tool": tool, "arguments": given}})
    assert call(0, "PowerShell", command="dir", timeout=5)[0] == [("tool", "Running a command"), ("step", guard.Step("0", "PowerShell", {"command": "dir"}, timeout=5, use="0"))]
    events, reply = call(1, "PowerShell", command=["rm"])
    assert not events and sent(reply)[0]["result"]["success"] is False
    assert sent(result("0", "x", True))[0]["id"] == 0 and sent(result(json.dumps("0"), "x", True))[0]["id"] == "0"
    events, reply = hear({"method": "item/commandExecution/requestApproval", "id": 3, "params": {"command": "dir"}})
    assert not events and "error" in sent(reply)[0]
    note = lambda method, **details: hear({"method": method, "params": {"threadId": "t", **details}})[0]
    for kind in ("commandExecution", "fileChange", "mcpToolCall"):
        _, (event, problem) = note("item/started", threadId="helper", item={"type": kind, "server": "x"})
        assert event == "done" and "without asking" in problem, kind
    assert note("item/started", item={"type": "webSearch", "query": "q"})[0] == ("step", guard.Step("", "WebSearch", {"query": "q"}))
    message = {"type": "agentMessage", "text": "Hi"}
    assert note("item/completed", item=message) == [("text", "Hi")] and not note("item/completed", threadId="helper", item=message)
    assert note("thread/tokenUsage/updated", tokenUsage={"last": {"inputTokens": 100, "cachedInputTokens": 60, "outputTokens": 5}}) == [("used", 45), ("size", (45, 100, ""))]
    assert note("turn/completed", turn={"status": "completed"}) == [("done", None)] and not note("turn/completed", threadId="helper", turn={"status": "completed"})
    assert note("turn/completed", turn={"status": "failed", "error": {"message": "boom"}}) == [("done", "boom")]
    assert "sign in to ChatGPT" in note("error", willRetry=True, error={"message": "unexpected status 401 Unauthorized"})[-1][1]
    assert codex.receive("not json") == codex.receive("[]") == ([], None)

    def run(code, timeout=0, stop_after=None):
        began = time.monotonic()
        started = lambda process: stop_after and threading.Timer(stop_after, end, [process]).start()
        with tempfile.TemporaryDirectory() as folder, mock.patch(f"{__name__}._shell", lambda code: [sys.executable, "-c", code]), mock.patch.object(guard, "WORKSPACE", folder):
            return *act(guard.Step("1", "PowerShell", {"command": code}, timeout=timeout), started=started), time.monotonic() - began
    assert run("import sys; print('hi', flush=True); print('no', file=sys.stderr)")[0].split() == ["hi", "no"]
    text, worked, _ = run("raise SystemExit(3)")
    assert not worked and "Exit code 3" in text
    text, worked, _ = run("import sys; sys.stdout.write('y' * 200000)")
    assert worked and len(text.encode()) < 31_000 and "170000 bytes left out" in text
    text, worked, took = run("import time; time.sleep(20)", 1000)
    assert not worked and "Stopped after 1 seconds" in text and took < 10
    _, worked, took = run("import time; time.sleep(20)", stop_after=0.3)
    assert not worked and took < 10
    if sys.platform == "win32":  # what guard has read must be what PowerShell gets
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(guard, "WORKSPACE", folder):
            text, worked = _run("Write-Output 'a \"b\" \\ é'; Write-Output \"c\\\"", 0, lambda process: None)
            assert worked and text.splitlines() == ['a "b" \\ é', "c\\"], text
            text, worked = _run("Get-Item 'no-such-file'", 0, lambda process: None)
            assert not worked and "no-such-file" in text and "CLIXML" not in text, text

    with tempfile.TemporaryDirectory() as folder, mock.patch.object(guard, "full", lambda path: path):
        file = Path(folder, "new", "a.txt")
        change = lambda tool, **given: act(guard.Step("1", tool, {"file_path": str(file), **given}))[1]
        assert change("Write", content="one\r\ntwo two") and change("Edit", old_string="one\ntwo ", new_string="1\n") and file.read_bytes() == b"1\r\ntwo"
        assert not change("Edit", old_string="x", new_string="y") and not change("Edit", old_string="1") and not change("Other") and not change("Write")
        assert not change("Write", content="\ud800") and file.read_bytes() == b"1\r\ntwo" and os.listdir(file.parent) == ["a.txt"]

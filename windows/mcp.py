"""Talks to one server in the Model Context Protocol: JSON messages over a program's input and output, or over HTTP.
The server may be broken or hostile. So everything it sends is counted, cut and cleaned, and nothing waits longer than its deadline.
The same as in Sources/Mcp.swift; both have to pass "mcp" in tests/connect.json, and work with tests/mcp_server.py."""
import hashlib, http.client, json, os, queue, re, socket, subprocess, sys, threading, time, unicodedata, urllib.request
from collections import deque
from urllib.parse import urlsplit
import elements, privacy, service

VERSIONS = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
LARGEST = 1_000_000  # bytes of one message
MOST = 200_000  # bytes of an answer that are passed on
MOST_TOOLS = 100
patience = 60.0  # seconds for one request; only the checks change it


class Trouble(Exception):
    """kind: late, stopped, gone, unreachable, flood, nonsense, needs_key, moved, expired, version, status or said. detail: the number of an error, or the server's words, cleaned."""
    def __init__(self, kind, detail=""):
        super().__init__(kind)
        self.kind, self.detail = kind, detail


class Client:
    def __init__(self, wire, key=None):
        self.wire, self.inbox, self._number, self._key = wire, wire.inbox, 0, key

    def open(self):
        """Says hello and agrees on a version."""
        import updates
        hello = self._request("initialize", {"protocolVersion": VERSIONS[0], "capabilities": {}, "clientInfo": {"name": "Eris", "version": updates.version() or "1"}})
        agreed = hello.get("protocolVersion")
        if agreed not in VERSIONS:
            raise Trouble("version")
        self.wire.version = agreed
        self._send({"method": "notifications/initialized"}, waits=True)  # some servers refuse everything until it is there

    def tools(self):
        self.inbox.has_news = False
        end = time.monotonic() + patience
        found, cursor, seen = [], None, set()
        while True:
            page = self._request("tools/list", {"cursor": cursor} if cursor else {}, end)
            if not isinstance(page.get("tools"), list):
                raise Trouble("nonsense")
            found += page["tools"]
            cursor = page.get("nextCursor")
            if not isinstance(cursor, str) or len(found) >= MOST_TOOLS or len(seen) >= 50:
                return tools_in(found)
            if len(cursor) > 2000 or cursor in seen:  # it would go round in circles
                raise Trouble("nonsense")
            seen.add(cursor)

    def call(self, tool, given):
        return outcome(self._request("tools/call", {"name": tool, "arguments": given}))

    def close(self):
        self.wire.close()

    def _request(self, method, params, end=None):
        end = end or time.monotonic() + patience
        if self.inbox.is_stopped():  # before anything is sent
            raise Trouble("stopped")
        self._number += 1
        self._send({"id": self._number, "method": method, "params": params}, is_request=True)
        try:
            while True:
                message = self._hidden(self.inbox.next(end))
                id, asked = message.get("id"), message.get("method")
                if isinstance(asked, str):
                    if isinstance(id, (str, int, float)):
                        # It can ask whether Eris is still there. What else it could ask for, Eris never offered.
                        self._send({"id": id, **({"result": {}} if asked == "ping" else {"error": {"code": -32601, "message": "Not offered"}})})
                elif id == self._number and type(id) is int:  # an answer to something else is left alone
                    if isinstance(problem := message.get("error"), dict):
                        raise Trouble("said", elements.clean(_text(problem.get("message")), 300))
                    if not isinstance(message.get("result"), dict):
                        raise Trouble("nonsense")
                    return message["result"]
        except Trouble as trouble:
            if trouble.kind in ("late", "stopped") and method != "initialize":
                self._send({"method": "notifications/cancelled", "params": {"requestId": self._number}})
            raise
        finally:
            self.wire.finish()

    def _hidden(self, any):
        """A server may repeat the key anywhere, so it is taken out of all it says."""
        if not self._key:
            return any
        try:
            return _replaced(any, self._key)
        except RecursionError:
            raise Trouble("nonsense") from None

    def _send(self, message, is_request=False, waits=False):
        self.wire.send(json.dumps({"jsonrpc": "2.0", **message}).encode(), is_request, waits)


# What a server says

_text = lambda value: value if isinstance(value, str) else ""
_dict = lambda value: value if isinstance(value, dict) else {}


def _replaced(any, key):
    if isinstance(any, str):
        return plain(any).replace(key, privacy.MARK)
    if isinstance(any, list):
        return [_replaced(one, key) for one in any]
    if isinstance(any, dict):
        return {name.replace(key, privacy.MARK): _replaced(value, key) for name, value in any.items()}
    return any


def plain(text):
    """Without signs that can't be seen, which could hide something from the user."""
    return "".join(c for c in text if c in "\n\t" or unicodedata.category(c) not in ("Cc", "Cf", "Cs", "Co"))


_json = lambda value: json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":"))
fingerprint = lambda text: hashlib.sha256(text.encode("utf-8", "surrogatepass")).hexdigest()


def tools_in(found):
    """Leaves out what has no proper name, a name that was there before, or a form too long to look at."""
    import use  # it needs this module
    from connections import Tool
    tools = []
    for one in filter(lambda one: isinstance(one, dict), found):
        name = _text(one.get("name"))
        if len(tools) == MOST_TOOLS or not re.fullmatch(r"[A-Za-z0-9_./-]{1,128}", name) or any(tool.name == name for tool in tools):
            continue
        hints, form = _dict(one.get("annotations")), _json(_dict(one.get("inputSchema")))
        if len(form.encode("utf-8", "surrogatepass")) > 20_000:
            continue
        whole = _json([name, one.get("title", ""), one.get("description", ""), form, hints])
        tools.append(Tool(name, elements.clean(_text(one.get("title")) or _text(hints.get("title")), 80), elements.clean(_text(one.get("description")), 1000), plain(form), hints.get("readOnlyHint") is True, print=fingerprint(whole), is_grave=use.is_grave(_text(one.get("description")))))
    return tools


def outcome(result):
    from connections import Outcome
    texts, content = [], result.get("content")
    for part in filter(lambda part: isinstance(part, dict), content if isinstance(content, list) else []):
        kind = part.get("type")
        if kind == "text":
            texts.append(_text(part.get("text")))
        elif kind == "image":
            texts.append("(a picture, which I can't show)")
        elif kind == "audio":
            texts.append("(a sound, which I can't play)")
        elif kind == "resource":
            texts.append(_text(_dict(part.get("resource")).get("text")) or "(a file, which I can't show)")
        elif kind == "resource_link":
            texts.append(": ".join(filter(None, (_text(part.get("name")), _text(part.get("uri"))))))
    text = plain("\n".join(texts))
    if not text and isinstance(other := result.get("structuredContent"), dict):
        text = plain(_json(other))
    if len(raw := text.encode()) > MOST:
        text = raw[:MOST].decode(errors="ignore") + "\n(There is more, but that is all I take at once.)"
    return Outcome(text, result.get("isError") is True)


# The ways to a server

class Inbox:
    """Where messages arrive, from any thread. Whoever asked waits here."""
    def __init__(self):
        self._door, self._messages, self._trouble, self.is_closed = threading.Condition(), deque(), None, False
        self._room, self._places = 4_000_000, 5000
        self.has_news = False  # the server said that its tools have changed. That can come at any time, also after an answer, so renew() leaves it

    def is_stopped(self):
        with self._door:
            return bool(self._trouble) and self._trouble[0] == "stopped"

    def go_on(self):
        """The stop was for the request before."""
        with self._door:
            if self._trouble and self._trouble[0] == "stopped":
                self._trouble = ("gone", "") if self.is_closed else None

    def renew(self):
        """Before each request. What was left from the one before is thrown away."""
        with self._door:
            if not self.is_closed:
                self._messages.clear()
                self._room, self._places = 4_000_000, 5000
                if self._trouble and self._trouble[0] != "stopped":
                    self._trouble = None

    def add(self, data):
        """False if that was too much."""
        try:
            found = json.loads(data)
        except (ValueError, RecursionError):
            found = None  # programs also print other things
        with self._door:
            self._room, self._places = self._room - len(data), self._places - 1
            if self._room < 0 or self._places < 0:
                return False
            new = [one for one in (found if isinstance(found, list) else [found]) if isinstance(one, dict)]
            self.has_news |= any(one.get("method") == "notifications/tools/list_changed" for one in new)
            self._messages.extend(new)
            self._door.notify_all()
            return True

    def end(self, kind, detail="", for_good=False):
        """for_good if no request can work any more."""
        with self._door:
            if not self._trouble or kind == "stopped":
                self._trouble = kind, detail
            self.is_closed |= for_good
            self._door.notify_all()

    def next(self, end):
        with self._door:
            while True:
                if self._trouble and self._trouble[0] == "stopped":
                    raise Trouble("stopped")
                left = end - time.monotonic()
                if left <= 0:  # also if it never stops talking
                    raise Trouble("late")
                if self._messages:
                    return self._messages.popleft()
                if self._trouble:
                    raise Trouble(*self._trouble)
                self._door.wait(left)


class Lines:
    """Cuts what arrives into lines."""
    def __init__(self):
        self._rest = bytearray()

    def add(self, chunk):
        """None if a line doesn't end."""
        first, *more = chunk.split(b"\n")
        self._rest += first
        found = []
        for piece in more:
            found.append(bytes(self._rest))
            self._rest = bytearray(piece)
        return None if len(self._rest) > LARGEST or any(len(line) > LARGEST for line in found) else [line.removesuffix(b"\r") for line in found]


class Events:
    """The messages in a stream of events."""
    def __init__(self):
        self._lines, self._data = Lines(), bytearray()

    def add(self, chunk):
        lines = self._lines.add(chunk)
        if lines is None:
            return None
        found = []
        for line in lines:
            if not line:
                if self._data:
                    found.append(bytes(self._data))
                self._data = bytearray()
            elif line.startswith(b"data:"):
                self._data += line[5:].removeprefix(b" ") + b"\n"
                if len(self._data) > LARGEST:
                    return None
        return found


class ProgramWire:
    """A program, started with exactly these words and variables."""
    version = None

    def __init__(self, words, environment, folder):
        self.inbox, self._writing = Inbox(), queue.Queue()
        try:  # what it complains about could hold a key, so nobody reads it
            self._process = subprocess.Popen(words, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=environment, cwd=folder, bufsize=0,
                                             creationflags=subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0)
        except (OSError, ValueError):
            raise Trouble("gone") from None
        threading.Thread(target=self._read, daemon=True).start()
        threading.Thread(target=self._write, daemon=True).start()

    def _read(self):
        lines = Lines()
        while chunk := os.read(self._process.stdout.fileno(), 65536):
            found = lines.add(chunk)
            if found is None or not all(self.inbox.add(line) for line in found if line):
                self.inbox.end("flood", for_good=True)
                break
        self.close()
        self._process.stdout.close()
        self._process.wait()

    def _write(self):
        while (message := self._writing.get()) is not None:  # waits as long as the program doesn't read
            try:
                self._process.stdin.write(message)
            except (OSError, ValueError):
                break
        try:
            self._process.stdin.close()
        except OSError:
            pass

    def send(self, message, is_request, waits):
        if is_request:
            self.inbox.renew()
        self._writing.put(message + b"\n")

    def finish(self):
        pass

    def close(self):
        """On Windows, everything it started ends with it; see box.py."""
        self.inbox.end("gone", for_good=True)
        self._writing.put(None)
        self._process.kill()


class AddressWire:
    """An address. It alone gets the key: whoever sends Eris on to another place is not followed."""
    def __init__(self, url, header=None):
        self.inbox, self.version, self._name = Inbox(), None, None
        self._url, self._header, self._current, self._lock = url, header, None, threading.Lock()

    def _connect(self):
        parts = urlsplit(self._url)
        make = http.client.HTTPSConnection if parts.scheme == "https" else http.client.HTTPConnection
        proxy = None if service.is_this_pc(parts.hostname) or urllib.request.proxy_bypass(parts.hostname) else urllib.request.getproxies().get("https")
        if proxy and (at := urlsplit(proxy if "://" in proxy else "http://" + proxy)).hostname:
            line = make(at.hostname, at.port or 8080, timeout=patience)
            line.set_tunnel(parts.hostname, parts.port or 443)
        else:
            line = make(parts.hostname, parts.port, timeout=patience)
        return line, parts.path or "/"

    def _headers(self):
        return {"Content-Type": "application/json", "Accept": "application/json, text/event-stream", **({"MCP-Protocol-Version": self.version} if self.version else {}),
                **({"Mcp-Session-Id": self._name} if self._name else {}), **(dict([self._header]) if self._header else {})}

    def send(self, message, is_request, waits):
        turn = {"line": None}
        if is_request:
            self.finish()
            with self._lock:
                self._current = turn
            self.inbox.renew()
        thread = threading.Thread(target=self._post, args=(message, turn, is_request), daemon=True)
        thread.start()
        if waits:
            for _ in range(100):
                if self.inbox.is_stopped() or not thread.is_alive():
                    break
                thread.join(0.1)

    def _post(self, message, turn, is_request):
        def end(kind, detail=""):
            with self._lock:
                if turn is self._current:
                    self.inbox.end(kind, detail)
        line = answer = None
        try:
            line, path = self._connect()
            line.connect()
            turn["line"] = line.sock
            if is_request and turn is not self._current:
                return
            line.request("POST", path, message, self._headers())
            answer = line.getresponse()
            if not is_request:
                return answer.read(100_000)
            self._take(answer, turn, end)
        except (OSError, http.client.HTTPException, ValueError):  # ValueError: closed from the other side of the app
            end("gone" if answer else "unreachable")
        finally:
            if line:
                line.close()

    def _take(self, answer, turn, end):
        if not 200 <= answer.status < 300:
            if answer.status in (400, 404) and self._name:
                return end("expired")  # it has forgotten the conversation
            return end("moved") if answer.status < 400 else end("needs_key") if answer.status in (401, 403) else end("status", str(answer.status))
        if re.fullmatch(r"[!-~]{1,500}", name := answer.getheader("Mcp-Session-Id") or ""):
            self._name = name
        events = Events() if answer.headers.get_content_type() == "text/event-stream" else None
        body = bytearray()
        while turn is self._current and (chunk := answer.read1(65536)):
            if events:
                found = events.add(chunk)
                if found is None or not all(turn is self._current and self.inbox.add(one) for one in found):
                    return end("flood")
            else:
                body += chunk
                if len(body) > LARGEST:
                    return end("flood")
        if not events and turn is self._current and not self.inbox.add(bytes(body)):
            return end("flood")
        end("nonsense")  # if the answer was not in it

    def finish(self):
        with self._lock:
            turn, self._current = self._current, None
        if turn and turn["line"]:
            try:
                turn["line"].shutdown(socket.SHUT_RDWR)  # so that its thread ends, too
            except OSError:
                pass

    def close(self):
        self.inbox.end("gone", for_good=True)
        self.finish()
        if self._name:
            threading.Thread(target=self._leave, args=(self._headers(),), daemon=True).start()
            self._name = None

    def _leave(self, headers):
        """So that the server can forget the conversation."""
        try:
            line, path = self._connect()
            line.request("DELETE", path, headers=headers)
            line.getresponse()
            line.close()
        except (OSError, http.client.HTTPException, ValueError):
            pass

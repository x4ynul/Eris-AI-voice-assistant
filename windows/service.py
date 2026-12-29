"""An AI service of the user's own: any address that speaks OpenAI's "Responses" protocol, such as LM Studio on this PC, a computer at home or a paid one.
The same as in Sources/Service.swift."""
import json, re, sys, urllib.error, urllib.request
from urllib.parse import urlsplit
import log, settings, vault

models = []  # at the last check
changes = 0  # grows with every new key, so that the connection is made anew
_known = {}


def _numbers(host):
    parts = host.split(".")
    return [int(p) for p in parts] if len(parts) == 4 and all(re.fullmatch(r"\d{1,3}", p) and int(p) < 256 for p in parts) else None


def is_this_pc(host):
    return host in ("localhost", "::1") or (_numbers(host) or [0])[0] == 127


def _is_near(host):
    n = _numbers(host)
    return is_this_pc(host) or host.endswith(".local") or bool(n) and (n[0] == 10 or n[:2] == [192, 168] or n[0] == 172 and 16 <= n[1] <= 31)


def address(typed, as_typed=False):
    """What was typed as an address that requests can go to, or None. Unencrypted only on this PC and at home, because the key and the user's words travel with it.
    as_typed for a connection: encrypted everywhere but on this PC, and with the path left alone."""
    text, is_plain = typed.strip(), is_this_pc if as_typed else _is_near
    if not text or re.search(r"\s", text):
        return None
    try:
        if "://" not in text:
            text = ("http://" if is_plain(urlsplit("http://" + text).hostname or "") else "https://") + text
        parts = urlsplit(text)
        host, port = parts.hostname or "", parts.port
    except ValueError:
        return None
    if (not re.fullmatch(r"[a-z0-9.:-]+", host) or "@" in parts.netloc or "?" in text or "#" in text
            or not (parts.scheme == "https" or parts.scheme == "http" and is_plain(host))):
        return None
    return f"{parts.scheme}://{f'[{host}]' if ':' in host else host}{f':{port}' if port else ''}{parts.path if as_typed else parts.path.rstrip('/') or '/v1'}"


url = lambda: address(settings.get("serviceAddress"))
host = lambda: urlsplit(url() or "").hostname or ""
is_here = lambda: is_this_pc(host())
is_near = lambda: _is_near(host())
title = lambda: "Local server" if is_here() else host() or "Other"


# The key, which only the user enters. Windows seals it; see vault.py. It belongs to one place, so it never goes to another after the address was changed.

def _origin():
    parts = urlsplit(url() or "")
    return f"{parts.scheme}://{parts.netloc}" if parts.netloc else None


is_key = lambda text: bool(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._~+/=:\-]{3,499}", text))


def key():
    origin, (place, _, sealed) = _origin(), settings.get("serviceKey").partition("|")
    if not origin or place != origin:
        return None
    if sealed not in _known:
        try:
            _known[sealed] = vault.unseal(sealed, "ai key " + origin)
        except (OSError, ValueError) as problem:
            log.add("the key of the AI service could not be opened", problem)
            return None
    return _known[sealed]


def set_key(text):
    """None removes it. Returns whether that worked."""
    global changes
    if not _origin() or text and not is_key(text):
        return False
    try:
        settings.put("serviceKey", f"{_origin()}|{vault.seal(text, 'ai key ' + _origin())}" if text else "")
    except OSError as problem:
        log.add("the key of the AI service could not be sealed", problem)
        return False
    changes += 1
    return key() == text


key_name = lambda: f"ERIS_AI_KEY_{changes}"  # Codex gets the key by this name, and nothing else does


class _NoDetours(urllib.request.HTTPRedirectHandler):  # another place must not get the key
    def redirect_request(self, *_):
        return None


def missing():
    """Asks for the list of models, which costs nothing. Slow: call it off the main thread."""
    global models
    if not url():
        return "no_address", ""
    request = urllib.request.Request(url() + "/models", headers={"Authorization": f"Bearer {key()}"} if key() else {})
    handlers = [_NoDetours, *([urllib.request.ProxyHandler({})] if is_near() else [])]
    found = []
    try:
        with urllib.request.build_opener(*handlers).open(request, timeout=8) as reply:
            data = json.loads(reply.read(5_000_000))
            found = sorted(m["id"] for m in data["data"] if isinstance(m.get("id"), str))
    except urllib.error.HTTPError as problem:
        if problem.code in (401, 403):
            return "signed_out", ""
    except (ValueError, LookupError, TypeError, AttributeError):
        pass  # it answers, but has no list
    except OSError:
        return "unreachable", ""
    models = found
    model = settings.get("customModel").strip()
    return ("no_model", "") if not model or found and model not in found else None


def _price(key):
    try:
        price = float(settings.get(key).replace(",", ".").strip(" $€£"))
    except ValueError:
        return None
    return price if 0 <= price < 100_000 else None


def cost(read, written):
    """In dollars, by the prices the user entered per million tokens. What it had read before may be cheaper, so this is the most it can be."""
    prices = _price("servicePriceIn"), _price("servicePriceOut")
    return None if prices == (None, None) else (read * (prices[0] or 0) + written * (prices[1] or 0)) / 1_000_000


def check():
    from unittest import mock
    if sys.platform != "win32":
        vault.pretend()
    for typed, wanted in [("localhost:1234", "http://localhost:1234/v1"), (" https://api.example.com/v1/ ", "https://api.example.com/v1"), ("openrouter.ai/api/v1", "https://openrouter.ai/api/v1"),
                          ("http://192.168.1.20:8080", "http://192.168.1.20:8080/v1"), ("studio.local:1234/v1", "http://studio.local:1234/v1"), ("http://[::1]:99/v1", "http://[::1]:99/v1"), ("HTTPS://API.example.com", "https://api.example.com/v1")]:
        assert address(typed) == wanted, (typed, address(typed))
    for wrong in ("", "http://api.example.com/v1", "http://10.evil.com", "http://127.0.0.1.evil.com", "https://me:secret@example.com", "https://example.com/v1?key=x", "file:///etc", "ftp://localhost",
                  "two words", "http://172.40.0.1", "http://localhost:99999", "http://["):
        assert address(wrong) is None, wrong
    assert is_this_pc("127.0.0.1") and not is_this_pc("192.168.1.2") and not is_this_pc("localhost.evil.com") and not is_this_pc("127.evil.com")
    assert is_key("sk-or-v1-abc123") and not any(map(is_key, ("a b", 'x" -s other', "line\nbreak", "-w", "")))
    with mock.patch.dict(settings._values, serviceAddress="https://one.example", serviceKey="", servicePriceIn="2,5", servicePriceOut=""), mock.patch.object(settings, "put", settings._values.__setitem__):
        assert set_key("secret-1") and key() == "secret-1" and "secret-1" not in settings.get("serviceKey") and cost(1_000_000, 5) == 2.5
        settings._values["serviceAddress"] = "https://two.example"
        assert key() is None  # another place
        settings._values["serviceAddress"] = "https://one.example"
        assert set_key(None) and key() is None

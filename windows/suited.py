"""What this PC can do, turned into one recommendation: an AI and a mode. The user takes it or not. Nothing is installed or downloaded by it. The same as in Sources/Suited.swift."""
import json, shutil, sys, threading
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import health, settings
import provider as ai


def advice(facts):
    """(the AI, the mode, why). facts["state"] holds the trouble of each AI, or "ready". What the user already chose wins if it works."""
    state, online, has_room, free = facts["state"], ("claude", "chatgpt"), facts["memory"] >= 15, facts["free"]  # a part of it can belong to the graphics
    ready = next((one for one in (facts["chosen"], *online, "local") if state.get(one) == "ready"), None)
    closed = next((one for one in online if state.get(one) == "signed_out"), None)
    almost = "local" if has_room and (free or 0) >= 20 and state.get("local") in ("no_model", "unreachable") else None
    provider = ready or closed or almost or ("chatgpt" if facts["chosen"] == "chatgpt" else "claude")
    is_local = provider == "local"
    mode = "eco" if facts["memory"] < 7 or is_local and not has_room else "performance" if facts["mode"] == "performance" and has_room else "balanced"
    if is_local:
        trouble = "still needs its model" if state["local"] == "no_model" else "isn't running"
        why = [f"The model runs on this PC, so {'nothing you say leaves it' if ready else f'it needs no account, but Ollama {trouble}'}."]
        if not has_room:
            why.append("Only a small one fits into the memory, and it makes more mistakes.")
    elif ready:
        why = [f"{ai.title(provider)} is ready, so you can start right away."]
    elif closed:
        why = [f"{ai.title(provider)} is installed and only needs you to sign in."]
    else:
        why = [f"{ai.title(provider)} isn't installed yet. That takes one command, which I show you first, and an account."]
    if mode == "eco":
        why.append("Eco mode leaves memory for your other apps.")
    if free is not None and free < 5:
        why.append(f"There is little space left on the disk: {free} GB.")
    return provider, mode, " ".join(why)


def look():
    """Asks the programs themselves, without a request to an AI. Slow: call it off the main thread."""
    everyone = ["claude", "chatgpt", "local", *(["custom"] if settings.get("provider") == "custom" else [])]
    with ThreadPoolExecutor(len(everyone)) as pool:
        state = {one: found[0] if found else "ready" for one, found in zip(everyone, pool.map(ai.missing, everyone))}
    try:
        free = round(shutil.disk_usage(Path.home()).free / 1e9)
    except OSError:
        free = None
    return {"chip": _chip(), "memory": settings.gigabytes(), "free": free, "chosen": settings.get("provider"), "mode": settings.get("mode"), "state": state}


def _chip():
    if sys.platform != "win32":
        return ""
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"HARDWARE\DESCRIPTION\System\CentralProcessor\0") as key:
            return " ".join(winreg.QueryValueEx(key, "ProcessorNameString")[0].split())
    except OSError:
        return ""


def words(facts):
    computer = ", ".join(filter(None, [facts["chip"], f"{facts['memory']} GB of memory", "" if facts["free"] is None else f"{facts['free']} GB free"]))
    programs = [f"{ai.title(one)} is ready" if trouble == "ready" else health.title(trouble, one) for one, trouble in facts["state"].items()]
    return f"{computer}. {'. '.join(programs)}."


def look_aside(post, then):
    def work():
        facts = look()
        post(lambda: then(facts))
    threading.Thread(target=work, daemon=True).start()


def check_shared(file):
    """With made-up computers. No program is asked."""
    for facts, provider, mode, part in json.loads(file.read_text("utf-8"))["start"]["suited"]:
        found = advice(facts)
        assert found[:2] == (provider, mode) and part in found[2], (facts, found)
        assert words({"chip": "Intel i9", **facts}).startswith(f"Intel i9, {facts['memory']} GB of memory")

#!/usr/bin/env python3
"""Measures what Eris costs on this Mac and fails if a budget is exceeded. Makes no sound and opens nothing.

    ./build.sh && python3 tests/measure.py

Reports the voice only if it is installed, and a running Eris only if there is one. See PERFORMANCE.md.
"""
import json, re, struct, subprocess, sys, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP, VOICE = ROOT / "build/Eris.app", Path.home() / "Library/Application Support/Eris/voice"
failed = []

if any(arg.split("=")[0] == "--velocity" for arg in sys.argv[1:]):
    import velocity_bench
    velocity_bench.main()
    sys.exit()


def report(what, value, unit, budget=None):
    is_over = budget is not None and value > budget
    print(f"{what:<42}{value:8.1f} {unit:<3}" + (f"  budget {budget}{'  OVER' if is_over else ''}" if budget is not None else ""))
    if is_over:
        failed.append(what)


def output(*command):
    return subprocess.run(command, capture_output=True, text=True).stdout


def memory(pid):
    """In megabytes, as Activity Monitor counts it."""
    found = re.search(r"Footprint: ([\d.]+) (KB|MB|GB)", output("footprint", "-p", str(pid)))
    return float(found[1]) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[found[2]] if found else 0


def seconds(clock):
    """"1-02:03:04", "02:03:04" or "3:04.5"."""
    days, _, rest = clock.strip().rpartition("-")
    total = 0
    for part in rest.split(":"):
        total = total * 60 + float(part)
    return total + int(days or 0) * 86400


def measure_voice():
    """Its samples go nowhere, so nothing is heard."""
    voice = subprocess.Popen([VOICE / ".venv/bin/python", "-I", ROOT / "voice/server.py", VOICE], stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def first_sound():
        begun, first = time.monotonic(), None
        voice.stdin.write(json.dumps({"gen": 1, "text": "It is half past two.", "voice": "bf_lily", "pace": 1.05}).encode() + b"\n")
        voice.stdin.flush()
        while count := struct.unpack("<II", voice.stdout.read(8))[1]:
            voice.stdout.read(count * 4)
            first = first or time.monotonic() - begun
        return first
    report("Voice: first sound, not loaded yet", first_sound(), "s", 8)
    report("Voice: first sound, loaded", first_sound(), "s", 2)
    report("Voice: memory while loaded", memory(voice.pid), "MB", 1100)
    voice.stdin.close()
    voice.wait(10)


def measure_running():
    for line in output("ps", "-axo", "pid=,etime=,time=,args=").splitlines():
        pid, age, used, program = line.split(None, 3)
        if program.split(" --")[0].endswith("/Eris.app/Contents/MacOS/Eris"):
            report("Running Eris: memory", memory(pid), "MB", 250)
            if seconds(age) > 3600:  # a shorter time says little about idling
                report(f"Running Eris: processor, over {seconds(age) / 3600:.0f} h", seconds(used) / seconds(age) * 100, "%", 1)


assert seconds("1-02:03:04") == 93784 and seconds("3:04.5") == 184.5
report("App size", sum(f.stat().st_size for f in APP.rglob("*") if f.is_file()) / 1_048_576, "MB", 100)
if (VOICE / "voices-v1.0.bin").exists():
    measure_voice()
measure_running()
if failed:
    sys.exit("Over budget: " + ", ".join(failed))

"""Offline measurements. No microphone, provider account, GUI or output device."""
import argparse
from collections import defaultdict
from contextlib import contextmanager
import json
import math
import re
from pathlib import Path
import statistics
import struct
import subprocess
import sys
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
VOICE = Path.home() / "Library/Application Support/Eris/voice"
APP = ROOT / "build/Eris.app/Contents/MacOS/Eris"


def summary(samples):
    ordered = sorted(samples)
    return statistics.median(ordered), ordered[math.ceil(len(ordered) * .95) - 1]


@contextmanager
def worker(command):
    start = time.perf_counter()
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        timer = threading.Timer(120, process.kill)
        timer.start()
        try:
            yield process, start
            process.stdin.close()
            if process.wait(10):
                raise RuntimeError("benchmark worker failed")
        finally:
            timer.cancel()
            if process.poll() is None:
                process.kill()


def native(results, count):
    for _ in range(count):
        with worker([APP, "--velocity-bench"]) as (process, start):
            for state in ("cold", "warm"):
                process.stdin.write(b"go\n")
                process.stdin.flush()
                line = process.stdout.readline()
                results[state + " process round trip (mixed)"].append((time.perf_counter() - start) * 1000)
                local, ai = map(float, line.split())
                results[state + " local time command"].append(local)
                results[state + " mock AI codec to sentence"].append(ai)
                start = time.perf_counter()


def request(process, gen, repeats=1):
    text = " ".join(["It is half past two."] * repeats)
    process.stdin.write(json.dumps(dict(gen=gen, text=text, voice="bf_lily", pace=1.05)).encode() + b"\n")
    process.stdin.flush()


def frame(process):
    gen, size = struct.unpack("<II", process.stdout.read(8))
    if len(process.stdout.read(size * 4)) != size * 4:
        raise EOFError("short PCM frame")
    return gen, size


def utterance(process, gen, start):
    first = None
    while True:
        number, size = frame(process)
        if number < gen:  # stale frames after interruption
            continue
        if number != gen:
            raise ValueError("unexpected generation")
        if not size:
            if first is None:
                raise ValueError("no audio")
            return first, (time.perf_counter() - start) * 1000
        if first is None:
            first = (time.perf_counter() - start) * 1000


def voice(results, count):
    python = VOICE / ".venv/bin/python"
    for _ in range(count):
        with worker([python, "-I", ROOT / "voice/server.py", VOICE]) as (process, start):
            for state in ("cold", "warm"):
                request(process, 1)
                first, end = utterance(process, 1, start)
                results[state + " voice first PCM"].append(first)
                results[state + " voice synthesis complete"].append(end)
                start = time.perf_counter()
            request(process, 2, repeats=8)
            number, size = frame(process)
            if number != 2 or not size:
                raise ValueError("no speech to interrupt")
            start = time.perf_counter()
            process.stdin.write(b'{"gen":3}\n')
            request(process, 3)
            results["interrupt to replacement PCM"].append(utterance(process, 3, start)[0])


def traces(results, lines):
    """Read only fixed, numeric fields. Repeated snapshots count once per completed ID."""
    seen = set()
    spans = {
        "endpoint": (None, "endpoint"),
        "transcription": ("endpoint", "transcript"),
        "routing voice": ("transcript", "routed"),
        "routing typed": ("typed", "routed"),
        "local command": ("routed", "localDone"),
        "preflight": ("routed", "connect"),
        "link setup": ("connect", "context"),
        "context preparation": ("context", "prepared"),
        "readiness wait": ("prepared", "ready"),
        "request encoding": ("ready", "submitted"),
        "provider path to first text": ("submitted", "firstText"),
        "first text to sentence": ("firstText", "sentence"),
        "sentence to TTS": ("sentence", "tts"),
        "TTS to PCM": ("tts", "pcm"),
        "PCM to output": ("pcm", "output"),
        "time to output": (None, "output"),
        "submission to provider completion": ("submitted", "providerDone"),
        "provider init (link lifetime)": (None, "initMS"),
        "PCM to play request": ("pcm", "playback"),
        "total": (None, "total"),
    }
    for line in lines:
        match = re.fullmatch(r"velocity ([0-9a-fA-F-]{36}) ms (.+)", line.strip())
        if not match or match[1] in seen:
            continue
        marks = {key: float(value) for key, value in
                 re.findall(r"\b([A-Za-z]+)=(\d{1,12}\.\d{3})(?= |$)", match[2])}
        if "total" not in marks:
            continue
        seen.add(match[1])
        if "interrupted" in marks or "cancelled" in marks:
            if "interrupted" in marks and "stop" in marks:
                results["stop dispatch"].append(marks["interrupted"] - marks["stop"])
            continue
        if "retry" in marks or "routed" not in marks:
            continue
        origin = "voice" if "endpoint" in marks else "typed" if "typed" in marks else "direct"
        route = "AI" if "connect" in marks else "quick" if "localDone" in marks else "other"
        for label, (a, b) in spans.items():
            if b in marks and (not a or a in marks):
                elapsed = marks[b] - marks.get(a, 0)
                if elapsed >= 0:
                    results[f"{origin} {route} / {label}"].append(elapsed)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--velocity", choices=("native", "voice", "all", "traces"), required=True)
    parser.add_argument("-n", type=int, default=20)
    options = parser.parse_args()
    if options.n < 1:
        parser.error("sample count must be positive")
    results = defaultdict(list)
    if options.velocity == "traces":
        traces(results, sys.stdin)
        if not results:
            parser.error("no eligible completed traces")
    for group in (native, voice):
        if options.velocity in ("all", group.__name__):
            group(results, options.n)
    for name, samples in results.items():
        median, p95 = summary(samples)
        print(f"{name:36} n={len(samples)} median={median:.3f} ms p95={p95:.3f} ms")

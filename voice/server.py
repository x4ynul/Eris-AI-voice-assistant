"""Speaks for the assistant. Reads JSON lines {"gen": n, "text": "...", "voice": "lily", "pace": 1.05} and writes audio frames.

Frame: uint32 gen, uint32 sample count, then float32 samples at 24 kHz. Count 0 ends an utterance.
A line without text only raises gen, which drops everything older (that is how it stops talking).

Usage: server.py FOLDER, where FOLDER holds kokoro-v1.0.onnx and voices-v1.0.bin. install.sh sets it all up.
"""
import json, os, queue, re, struct, sys, threading
import numpy as np
from kokoro_onnx import Kokoro

folder = sys.argv[1]
jobs, latest = queue.Queue(), 0


def read():
    global latest
    for line in sys.stdin:
        job = json.loads(line)
        latest = job["gen"]
        if "text" in job:
            jobs.put(job)
    os._exit(0)  # the app quit


def send(gen, samples=()):
    data = np.asarray(samples, dtype="<f4")
    sys.stdout.buffer.write(struct.pack("<II", gen, len(data)) + data.tobytes())
    sys.stdout.buffer.flush()


threading.Thread(target=read, daemon=True).start()
kokoro = Kokoro(f"{folder}/kokoro-v1.0.onnx", f"{folder}/voices-v1.0.bin")
speak = lambda text, voice, pace: kokoro.create(text, voice=f"bf_{voice}", speed=pace, lang="en-gb")[0]
speak("Ready.", "lily", 1.0)  # the first run is slow, so get it over with
while True:
    job = jobs.get()
    for sentence in re.split(r"(?<=[.!?])\s+", job["text"].strip()):
        if job["gen"] != latest:
            break
        if re.search(r"\w", sentence):
            try:
                send(job["gen"], speak(sentence, job["voice"], job["pace"]))
            except Exception as error:
                print(error, file=sys.stderr)
    send(job["gen"])

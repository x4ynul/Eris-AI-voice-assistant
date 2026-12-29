"""Speaks for the assistant. Reads JSON lines {"gen": n, "text": "...", "voice": "bf_lily", "pace": 1.05, "language": "fr-fr"} and writes audio frames.

Frame: uint32 gen, uint32 sample count, then float32 samples at 24 kHz. Count 0 ends an utterance.
A line without text only raises gen, which drops everything older (that is how it stops talking).

Usage: server.py FOLDER, where FOLDER holds kokoro-v1.0.onnx and voices-v1.0.bin. install.sh sets it all up.
       server.py FOLDER --add FILE copies a voice made for Kokoro into FOLDER/added and prints {"voice": "added:name"} or {"problem": "..."}.
"""
import io, json, os, pickletools, queue, re, struct, sys, threading, time, zipfile
from pathlib import Path
import numpy as np

folder = sys.argv[1]


def voice_data(file):
    """The numbers of a voice. A .pt file of PyTorch is a pickle, which could run commands when it is loaded, so it never is: this only reads
    what it says about its one block of numbers. A .bin file is just the numbers."""
    if not os.path.isfile(file):  # a device never ends
        raise ValueError("it is not a file")
    with open(file, "rb") as source:
        data = source.read(5_000_001)
    if len(data) > 5_000_000:
        raise ValueError("it is too big")
    if data[:2] == b"PK":
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            parts = {info.filename.split("/", 1)[-1]: info for info in archive.infolist()}
            # PyTorch never compresses. A small compressed file could unpack to more than the memory holds.
            if any(info.compress_type or info.file_size > 5_000_000 for info in archive.infolist()) or sum(name.startswith("data/") for name in parts) != 1 or parts["data.pkl"].file_size > 10_000:
                raise ValueError("it holds something else")
            if "byteorder" in parts and archive.read(parts["byteorder"]) != b"little":
                raise ValueError("its numbers are in another order")
            steps = [(step.name, value) for step, value, _ in pickletools.genops(archive.read(parts["data.pkl"]))]
            data = archive.read(parts["data/0"])
        made_of = {value for name, value in steps if name in ("GLOBAL", "INST")}
        numbers = [value for name, value in steps if name.startswith("BININT")]
        rows = len(data) // 1024
        # How many numbers, where they start, the shape and the steps between them.
        if made_of != {"torch._utils _rebuild_tensor_v2", "torch FloatStorage", "collections OrderedDict"} or any(name == "STACK_GLOBAL" for name, _ in steps) \
                or numbers[:6] != [rows * 256, 0, rows, 1, 256, 256] or numbers[7:] != [1]:
            raise ValueError("it holds something else")
    if len(data) not in (510 * 1024, 511 * 1024):
        raise ValueError("it has the wrong size")
    data = np.frombuffer(data, "<f4")
    if not (np.isfinite(data).all() and 0.01 < np.abs(data).max() < 20):
        raise ValueError("its numbers make no sense")
    return data.reshape(-1, 1, 256)


def add(file):
    try:
        data = voice_data(file)
    except Exception as problem:  # a damaged file can fail anywhere
        return {"problem": f"This isn't a voice for Kokoro: {problem if type(problem) is ValueError else 'it is damaged or of another kind'}."}
    name = re.sub(r"[^\w-]+", "_", Path(file).stem).strip("_")[:40] or "voice"
    try:
        place, count, first = Path(folder, "added"), 1, name
        place.mkdir(exist_ok=True)
        while (target := place / f"{name}.bin").exists() and target.read_bytes() != data.tobytes():  # another voice with the same name
            count += 1
            name = f"{first}_{count}"
        draft = target.with_suffix(".tmp")
        draft.write_bytes(data.tobytes())
        os.replace(draft, target)
    except OSError:
        return {"problem": "The voice could not be saved."}
    return {"voice": f"added:{name}"}


if sys.argv[2:3] == ["--add"]:
    print(json.dumps(add(sys.argv[3])))
    sys.exit()

from kokoro_onnx import Kokoro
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


def speak(text, voice, pace, language=""):
    name = voice.removeprefix("added:")
    try:
        if voice != name and re.fullmatch(r"[\w-]+", name):
            style = voice_data(f"{folder}/added/{name}.bin")
        else:
            name = name if "_" in name else f"bf_{name}"  # up to 1.2.2 it was only "lily"
            style = kokoro.get_voice_style(name)
    except Exception as error:  # removed, or damaged
        print(error, file=sys.stderr)
        name, style = "bf_lily", kokoro.get_voice_style("bf_lily")
    # The first letter of a name says where the voice is from. All of them speak English, unless the line names a language.
    return kokoro.create(text, voice=style, speed=pace, lang=language or ("en-gb" if name.startswith("b") and name[1:3] in ("f_", "m_") else "en-us"))[0]


speak("Ready.", "bf_lily", 1.0)  # the first run is slow, so get it over with
gen, heard_until = 0, 0.0  # when the audio sent so far will have been played
while True:
    job = jobs.get()
    if job["gen"] != gen:
        gen, heard_until = job["gen"], 0.0
    # The last pattern cuts a run-on sentence, which would otherwise keep the user waiting.
    parts = [s.strip() for s in re.findall(r".{1,220}(?:\s|$)|.{1,220}", "\n".join(re.split(r"(?<=[.!?])\s+", job["text"].strip()))) if re.search(r"\w", s)]
    while parts and job["gen"] == latest:
        part = parts.pop(0)
        # Nothing is playing, so start with the first phrase instead of making the user wait for a long sentence.
        phrase = re.match(r".{12,}?[,;:\u2014](?=\s.{12,})", part)
        if phrase and len(part) > 45 and time.monotonic() >= heard_until:
            parts.insert(0, part[phrase.end():].strip())
            part = phrase.group()
        try:
            samples = speak(part, job["voice"], job["pace"], job.get("language", ""))
            send(gen, samples)
            heard_until = max(heard_until, time.monotonic()) + len(samples) / 24000
        except Exception as error:
            print(error, file=sys.stderr)
    send(gen)

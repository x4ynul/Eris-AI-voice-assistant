"""The voices that can be chosen: those that came with Kokoro, and those the user added."""
import json, re, subprocess, sys, threading, zipfile
from pathlib import Path
import settings
from provider import HIDDEN

GROUPS = {"bf": "British women", "bm": "British men", "af": "American women", "am": "American men"}
_LANGUAGES = {"e": "Spanish", "f": "French", "h": "Hindi", "i": "Italian", "j": "Japanese", "p": "Portuguese", "z": "Chinese"}
SERVER = Path(__file__).resolve().parent.parent / "voice" / "server.py"


def chosen():
    """Such as "bf_lily". Up to 1.2.2 it was "voice", with names such as "lily". That stays, so that an older version still finds one it knows."""
    return settings.get("voiceName") or f"bf_{settings.get('voice')}"


def python():
    here = Path(sys.executable)
    return here.with_name("python.exe") if sys.platform == "win32" else here  # pythonw has no input or output


def _folder():
    return settings.folder / "voice"


def included():
    try:
        with zipfile.ZipFile(_folder() / "voices-v1.0.bin") as archive:
            return sorted(name[:-4] for name in archive.namelist() if re.fullmatch(r"[a-z][fm]_[a-z]+\.npy", name)) or ["bf_lily"]
    except (OSError, zipfile.BadZipFile):
        return ["bf_lily"]


def added():
    return sorted(f"added:{file.stem}" for file in (_folder() / "added").glob("*.bin"))


def title(id):
    """"bf_lily" is Lily, "ff_siwis" is Siwis, French, and "added:my_voice" is my voice."""
    if id.startswith("added:"):
        return id[6:].replace("_", " ")
    name, language = id[3:].capitalize(), _LANGUAGES.get(id[:1])
    return f"{name}, {language}, {'man' if id[1:2] == 'm' else 'woman'}" if language else name


def add(file, then):
    """server.py checks the file, and copies only the numbers in it. Calls then(voice, problem), on another thread."""
    def work():
        try:
            done = subprocess.run([python(), "-I", SERVER, _folder(), "--add", file], capture_output=True, stdin=subprocess.DEVNULL, creationflags=HIDDEN, timeout=60)
            answer = json.loads(done.stdout)
        except (OSError, ValueError, subprocess.TimeoutExpired):
            answer = {}
        then(answer.get("voice"), None if "voice" in answer else answer.get("problem", "The voice could not be added."))
    threading.Thread(target=work, daemon=True).start()


def remove(id):
    (_folder() / "added" / f"{id[6:]}.bin").unlink(missing_ok=True)


def check():
    import queue, struct, tempfile
    from unittest import mock
    for saved, id in (({"voice": "emma", "voiceName": ""}, "bf_emma"), ({"voice": "emma", "voiceName": "added:mine"}, "added:mine")):
        with mock.patch.object(settings, "get", saved.get):
            assert chosen() == id
    assert title("bf_lily") == "Lily" and title("ff_siwis") == "Siwis, French, woman" and title("added:my_voice") == "my voice"
    before = settings.folder
    with tempfile.TemporaryDirectory() as place:
        settings.folder = place = Path(place)
        _folder().mkdir()
        try:
            assert included() == ["bf_lily"]
            number = lambda n: b"J" + struct.pack("<i", n)
            text = lambda words: b"X" + struct.pack("<I", len(words)) + words.encode()

            def pickled(rebuild="torch._utils\n_rebuild_tensor_v2", kind="torch\nFloatStorage", rows=510, across=256):
                """What torch.save writes for a voice."""
                return (b"\x80\x02c" + rebuild.encode() + b"\n((" + text("storage") + b"c" + kind.encode() + b"\n" + text("0") + text("cpu") + number(rows * 256) + b"tQ" + number(0)
                        + b"(" + number(rows) + number(1) + number(across) + b"t(" + number(256) + number(256) + number(1) + b"t\x89ccollections\nOrderedDict\n)RtR.")
            numbers = struct.pack("<f", 0.5) * (510 * 256)

            def made(name, pickle, data=numbers, how=zipfile.ZIP_STORED):
                with zipfile.ZipFile(place / name, "w", how) as archive:
                    archive.writestr("a/data.pkl", pickle)
                    archive.writestr("a/data/0", data)
                return place / name
            (place / "raw.bin").write_bytes(numbers)
            (place / "short.bin").write_bytes(numbers[:-4])
            (place / "nan.bin").write_bytes(struct.pack("<f", float("nan")) * (510 * 256))
            (place / "text.pt").write_text("hello")
            cases = {made("af_my voice.pt", pickled()): "added:af_my_voice", place / "raw.bin": "added:raw", place / "short.bin": None, place / "nan.bin": None, place / "text.pt": None,
                     place / "missing.pt": None, made("evil.pt", pickled("os\nsystem")): None, made("half.pt", pickled(kind="torch\nHalfStorage")): None,
                     made("shape.pt", pickled(across=128)): None, made("cut.pt", pickled(), numbers[:-1024]): None,
                     made("packed.pt", pickled(), how=zipfile.ZIP_DEFLATED): None}
            answers = queue.Queue()
            for file in cases:
                add(file, lambda voice, problem, file=file: answers.put((file, voice, problem)))
            for _ in cases:
                file, voice, problem = answers.get(timeout=90)
                assert voice == cases[file] and bool(problem) == (voice is None), (file.name, voice, problem)
            assert added() == ["added:af_my_voice", "added:raw"] and (_folder() / "added" / "af_my_voice.bin").read_bytes() == numbers
            (place / "raw.bin").write_bytes(struct.pack("<f", 0.25) * (510 * 256))
            for voice in ("added:raw_2", "added:raw_2"):  # another one with the same name, and the same one again
                add(place / "raw.bin", lambda *answer: answers.put(answer))
                assert answers.get(timeout=90) == (voice, None)
            remove("added:raw"), remove("added:raw_2"), remove("added:raw_2")
            assert added() == ["added:af_my_voice"]
        finally:
            settings.folder = before

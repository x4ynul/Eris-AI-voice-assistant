"""Plays speech from the neural voice in ../voice/server.py, which the Mac app uses too."""
import hashlib, json, os, queue, re, struct, subprocess, threading, time
from collections import deque
from pathlib import Path
import numpy as np
import log, manner, privacy, pronunciation, settings, voices
from provider import HIDDEN

RATE, BLOCK = 24000, 1200


def is_speakable(text):
    """The voice only knows English; other alphabets would come out as noise."""
    letters = [c for c in text if c.isalpha()]
    return sum(ord(c) < 0x250 for c in letters) * 2 >= len(letters)


def _is_sound(samples):
    """A damaged file could be silent, or very loud."""
    size = np.abs(samples)
    return len(samples) > 2400 and bool((size <= 1.5).all() and (size > 0.01).any())  # what isn't a number fails the first


class Speaker:
    def __init__(self, post):
        self._post = post  # runs a function on the main thread
        self.on_start = self.on_idle = self.on_failure = lambda: None
        self.on_level = lambda level: None
        self.is_speaking = False
        self.is_answering = False  # her name; then it is the user's turn, whatever else she is doing
        self.saying = ""  # since it last fell silent
        self._generation = 1
        self._utterances = 0  # still being generated
        self._chunks = deque()  # still being played
        self._stream = self._process = self._recording = None
        self._last_used = self._last_sound = time.monotonic()
        self._read_until = 0.0
        self._requests = queue.Queue()
        if not settings.get("onboarded"):
            self._start_voice()  # it says hello after the questions

    @property
    def is_loaded(self):
        return bool(self._process) and self._process.poll() is None

    def warm(self):
        """Gets the voice ready while the user is still talking."""
        self._last_used = time.monotonic()
        if not self._process or self._process.poll() is not None:
            self._start_voice()

    def check(self):
        """Call this every few seconds. The voice takes half a gigabyte or more, so it waits until someone talks, and leaves again after a while; and restart a stuck one."""
        now = time.monotonic()
        is_unused = not self.is_speaking and now - self._last_used > (600 if settings.get("silentMode") else settings.mode()["voice"])
        is_stuck = self._utterances and not settings.get("silentMode") and not self._stream and now - max(self._last_sound, self._last_used) > 60
        if self._process and self._process.poll() is None and (is_unused or is_stuck):
            self._process.kill()

    def say(self, text, is_kept=False, is_aloud=True):
        """is_kept is for short words said often. Their sound is kept on disk, so they come at once, even while the voice is still loading."""
        was_speaking, self.is_speaking = self.is_speaking, True
        text = pronunciation.applied(text)  # the microphone hears it as it sounds
        self.saying += " " + text
        self._utterances += 1
        if not was_speaking:
            self.on_start()  # from now on it may hear itself
        self.is_answering = self.is_answering or is_kept
        if is_kept and not was_speaking and not settings.get("silentMode") and is_speakable(text):
            file = self._file(text)
            try:
                sound = np.fromfile(file, "<f4") if file.stat().st_size < 4_000_000 else ()
            except OSError:
                sound = ()
            if _is_sound(sound):
                self._chunks.append(sound)
                self._play()
                if self._stream:
                    self._utterances -= 1
                    return self.warm()
            self._recording = None if privacy.is_on else (file, [])
        if settings.get("silentMode"):
            return self._leave_on_screen(text, 900)
        if is_aloud:
            self.warm()
        if not is_aloud or not is_speakable(text):
            return self._leave_on_screen(text, 40)
        self._send(text=re.sub(r"[*`#]", "", text), voice=voices.chosen(), pace=manner.speed())

    def _leave_on_screen(self, text, longest):
        from PySide6.QtCore import QTimer
        generation = self._generation
        def read():
            if generation == self._generation and self.is_speaking:
                self._utterances = max(0, self._utterances - 1)  # it is 0 already if the voice ended meanwhile
                if not self._stream:
                    self._idle(generation)
        now = time.monotonic()  # sentences are read one after the other
        self._read_until = max(now, self._read_until) + min(longest, max(1, len(text) * (0.05 if is_speakable(text) else 0.15)))
        QTimer.singleShot(int(1000 * max(3, self._read_until - now)), read)

    def stop(self):
        self._generation += 1
        self._recording = None
        self._end()
        self._send()

    def _end(self):
        self.is_speaking, self.is_answering, self.saying = False, False, ""
        self._utterances = 0
        self._read_until = 0.0
        if self._stream:
            from audio import close_stream
            close_stream(self._stream)
            self._stream = None
        self._chunks.clear()

    def _send(self, **message):
        self._requests.put(json.dumps({"gen": self._generation, **message}).encode() + b"\n")

    def _start_voice(self):
        try:
            process = subprocess.Popen([voices.python(), "-I", voices.SERVER, settings.folder / "voice"], stdin=subprocess.PIPE,
                                       stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, creationflags=HIDDEN)
        except OSError:
            process = None
        self._process, self._requests = process, queue.Queue()
        threading.Thread(target=self._write, args=(process, self._requests), daemon=True).start()
        threading.Thread(target=self._read, args=(process, self._requests), daemon=True).start()

    @staticmethod
    def _write(process, requests):
        """Has its own thread because a voice that is still starting doesn't read yet."""
        while process and (line := requests.get()):
            try:
                process.stdin.write(line)
                process.stdin.flush()
            except OSError:
                return  # _voice_ended carries on without sound

    def _read(self, process, requests):
        while process and len(header := process.stdout.read(8)) == 8:
            generation, count = struct.unpack("<II", header)
            data = process.stdout.read(count * 4)
            if len(data) < count * 4:
                break
            self._post(lambda g=generation, d=data: self._receive(g, np.frombuffer(d, "<f4")))
        requests.put(None)
        self._post(lambda: self._voice_ended(process))

    def _receive(self, generation, samples):
        if generation != self._generation or not self.is_speaking:
            return  # stopped since
        self._last_sound = time.monotonic()
        if len(samples):
            if self._recording:
                self._recording[1].append(samples)
            self._chunks.append(samples)
            if not self._stream:
                self._play()
        else:
            self._utterances -= 1
            self._keep()
            if not self._stream:
                self._idle(generation)

    @staticmethod
    def _file(text):
        return settings.folder / "sounds" / hashlib.sha256(f"{voices.chosen()}|{manner.speed()}|{text}".encode()).hexdigest()[:24]

    def _keep(self):
        (file, parts), self._recording = self._recording or (None, []), None
        if not parts or not _is_sound(np.concatenate(parts)):
            return
        try:
            file.parent.mkdir(parents=True, exist_ok=True)
            if len(old := list(file.parent.iterdir())) >= 12:  # with another voice, speed or name, the old ones are of no use
                for one in old:
                    one.unlink()
            draft = file.with_suffix(".tmp")
            draft.write_bytes(np.concatenate(parts).astype("<f4").tobytes())
            os.replace(draft, file)
        except OSError as problem:
            log.add("a sound was not kept", problem)

    def _play(self):
        import sounddevice as sd
        from audio import open_stream
        generation, silent = self._generation, 0

        def callback(out, frames, when, status):
            nonlocal silent
            filled = 0
            while filled < frames and self._chunks:
                chunk = self._chunks.popleft()
                part = chunk[:frames - filled]
                out[filled:filled + len(part), 0] = part
                filled += len(part)
                if len(part) < len(chunk):
                    self._chunks.appendleft(chunk[len(part):])
            out[filled:] = 0
            level = min(1.0, float(np.sqrt(np.mean(out * out))) * 5)
            self._post(lambda: self.is_speaking and self.on_level(level))
            silent = 0 if filled else silent + frames
            if silent > RATE * 0.3 and not self._utterances:  # the last words have left the speakers by now
                silent = float("-inf")
                self._post(lambda: self._idle(generation))
        try:
            self._stream = open_stream(sd.OutputStream, samplerate=RATE, blocksize=BLOCK, callback=callback)
        except (sd.PortAudioError, ValueError):
            self._chunks.clear()  # no speakers: the captions still show the answer

    def _idle(self, generation):
        # Another sentence may have been queued since the callback looked.
        if generation != self._generation or not self.is_speaking or self._utterances:
            return
        was_answering = self.is_answering
        self._end()
        self.is_answering = was_answering
        self.on_level(0.0)
        self.on_idle()
        self.is_answering = False

    def _voice_ended(self, process):
        """The captions still show the answer, so carry on without sound; the next reply restarts the voice."""
        if process is self._process and self._utterances and not settings.get("silentMode"):
            self._utterances, self._recording = 0, None
            self.on_failure()
            if not self._stream:
                self._idle(self._generation)


def check():
    """The voice waits until it is needed. It is not started here."""
    from unittest import mock
    with mock.patch.object(Speaker, "_start_voice") as start, mock.patch.object(settings, "get", {"onboarded": True, "pace": 1.0, "pronunciations": {}}.get):
        speaker = Speaker(lambda work: None)
        assert not start.called, "the voice starts before anyone talks"
        speaker.say("Hello.")
        assert start.call_count == 1
    with mock.patch.object(Speaker, "_start_voice") as start, mock.patch.object(settings, "get", {"onboarded": False}.get):
        Speaker(lambda work: None)
        assert start.called, "the first hello comes late"
    import tempfile, types
    values = {"onboarded": True, "silentMode": False, "pace": 1.0, "pronunciations": {"Nguyen": "Win"}}
    with tempfile.TemporaryDirectory() as place, mock.patch.object(Speaker, "_start_voice") as start, mock.patch.object(settings, "get", values.get), \
            mock.patch.object(settings, "folder", Path(place)), mock.patch.object(voices, "chosen", lambda: "bf_lily"):
        speaker, sent, played = Speaker(lambda work: None), [], []
        speaker._send, speaker._play = lambda **message: sent.append(message), lambda: played.append(1)
        speaker.say("Yes?", is_kept=True)
        for sound in (np.ones(2500, "<f4"), np.ones(500, "<f4"), np.zeros(0, "<f4")):
            speaker._receive(speaker._generation, sound)
        assert sent[0]["text"] == "Yes?" and not speaker.is_speaking
        sent.clear()
        speaker._play = lambda: setattr(speaker, "_stream", types.SimpleNamespace())
        speaker.say("Yes?", is_kept=True)  # now it comes from the disk
        assert not sent and speaker._utterances == 0 and len(speaker._chunks[0]) == 3000 and speaker.is_answering
        speaker._stream = None
        speaker.stop()
        sent.clear()
        speaker.say("Yes, Nguyen?")
        assert sent[0]["text"] == "Yes, Win?" and speaker.saying == " Yes, Win?"
        speaker.stop()
        assert not speaker.is_answering and not _is_sound(np.zeros(3000)) and not _is_sound(np.full(3000, np.nan)) and not _is_sound(np.full(3000, 9.0))

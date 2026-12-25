"""Plays speech from the neural voice in ../voice/server.py, which the Mac app uses too."""
import json, re, struct, subprocess, sys, threading
from collections import deque
from pathlib import Path
import numpy as np
import settings
from provider import HIDDEN

RATE, BLOCK = 24000, 1200


class Speaker:
    def __init__(self, post):
        self._post = post  # runs a function on the main thread
        self.on_idle = lambda: None
        self.on_level = lambda level: None
        self.is_speaking = False
        self._generation = 1
        self._utterances = 0  # still being generated
        self._chunks = deque()  # still being played
        self._stream = self._process = None
        self._start_voice()

    def say(self, text):
        if not self._process or self._process.poll() is not None:
            self._start_voice()
        self.is_speaking = True
        self._utterances += 1
        self._send(text=re.sub(r"[*`#]", "", text), voice=settings.get("voice"), pace=settings.get("pace"))

    def stop(self):
        self._generation += 1
        self._end()
        self._send()

    def _end(self):
        self.is_speaking = False
        self._utterances = 0
        if self._stream:
            from audio import close_stream
            close_stream(self._stream)
            self._stream = None
        self._chunks.clear()

    def _send(self, **message):
        try:
            self._process.stdin.write(json.dumps({"gen": self._generation, **message}).encode() + b"\n")
            self._process.stdin.flush()
        except (OSError, AttributeError):
            pass  # _voice_ended carries on without sound

    def _start_voice(self):
        python = Path(sys.executable)
        if sys.platform == "win32":
            python = python.with_name("python.exe")  # pythonw has no input or output
        server = Path(__file__).resolve().parent.parent / "voice" / "server.py"
        try:
            process = subprocess.Popen([python, "-I", server, settings.folder / "voice"], stdin=subprocess.PIPE,
                                       stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, creationflags=HIDDEN)
        except OSError:
            process = None
        self._process = process
        threading.Thread(target=self._read, args=(process,), daemon=True).start()

    def _read(self, process):
        while process and len(header := process.stdout.read(8)) == 8:
            generation, count = struct.unpack("<II", header)
            data = process.stdout.read(count * 4)
            if len(data) < count * 4:
                break
            self._post(lambda g=generation, d=data: self._receive(g, np.frombuffer(d, "<f4")))
        self._post(lambda: self._voice_ended(process))

    def _receive(self, generation, samples):
        if generation != self._generation or not self.is_speaking:
            return  # stopped since
        if len(samples):
            self._chunks.append(samples)
            if not self._stream:
                self._play()
        else:
            self._utterances -= 1
            if not self._stream:
                self._idle(generation)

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
        self._end()
        self.on_level(0.0)
        self.on_idle()

    def _voice_ended(self, process):
        """The captions still show the answer, so carry on without sound; the next reply restarts the voice."""
        if process is self._process and self._utterances:
            self._utterances = 0
            if not self._stream:
                self._idle(self._generation)

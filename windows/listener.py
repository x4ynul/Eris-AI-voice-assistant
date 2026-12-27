"""Turns speech into text on this PC with Whisper, either on demand or while standing by for the wake word."""
import queue, sys, threading, time
from collections import deque
import numpy as np
import settings, wakeword

RATE, BLOCK = 16000, 512
SECONDS = BLOCK / RATE


class Listener:
    def __init__(self, post):
        self._post = post  # runs a function on the main thread
        self.on_text = self.on_level = self.on_wake = lambda value: None
        self._mode = "off"  # off, armed (recording a moment ahead), standby or active
        self._stream = None
        self._completion = None
        self._generation = 0
        self._work = queue.Queue()
        self._pending = 0
        self._broken = False
        self._background = 0.01  # how loud the room usually is
        self._last_loud = self._last_block = time.monotonic()
        self._had_voice = 0.0
        self._reset()
        threading.Thread(target=self._recognise, daemon=True).start()

    def _reset(self):
        self._generation += 1
        self._audio = []  # the sentence so far; in standby, empty until the room gets louder than usual
        self._recent = deque(maxlen=int(1.5 / SECONDS))  # the moment before speech was noticed
        self._loud_blocks = 0
        self._text = ""
        self._fresh = False  # something was said since the last look
        self._looked_at = 0
        self._heard_speech = self._closing = False

    # Main thread

    def arm(self):
        """Starts recording a moment before listening, because opening a microphone takes a while and people talk at once."""
        if self._mode == "off" and not self._broken and not self._open_microphone():
            self._mode = "armed"

    def start(self, is_fresh=False):
        """Returns a message for the user if listening could not start. is_fresh leaves out what was heard just before."""
        is_open = self._stream and not self._completion and not self._is_stuck()
        before, had_voice = list(self._recent), self._had_voice
        if self._broken:
            self.stop()
            return "My speech recognition didn't load. Run the installer again."
        if is_open:
            self._reset()
        else:
            self.stop()
            if problem := self._open_microphone():
                return problem
        self._mode = "active"
        if is_open and not is_fresh:
            self._audio = before
            self._fresh = self._heard_speech = had_voice > time.monotonic() - 1.5
        return None

    def stand_by(self):
        if self._mode == "armed":
            self.stop()
        if self._mode == "off" and not self._broken and not self._open_microphone():
            self._mode = "standby"

    def leave_standby(self):
        if self._mode in ("armed", "standby"):
            self.stop()

    def _is_stuck(self):
        return time.monotonic() - self._last_block > 3

    def check(self):
        """Call this every few seconds: unplugging a microphone silently ends its stream."""
        if self._mode not in ("active", "standby") or self._completion or not self._is_stuck():
            return
        self._close_microphone()
        if self._mode == "standby":
            self._reset()  # while active, keep what was said
        self._open_microphone()  # if that fails, the next check tries again

    def quiet_for(self):
        return time.monotonic() - self._last_loud

    def finish(self, completion):
        if self._mode != "active":
            return completion("")
        self._completion = completion
        self._close_microphone()
        if self._heard_speech and self._audio and not self._broken:
            self._look(final=True)
        else:
            self._deliver("")

    def stop(self):
        self._mode = "off"
        self._completion = None
        self._close_microphone()
        self._reset()

    def _open_microphone(self):
        import sounddevice as sd
        from audio import open_stream
        def callback(data, frames, when, status):
            block = data[:, 0].copy()
            self._post(lambda: self.hear(block))
        self._last_loud = self._last_block = time.monotonic()
        try:
            self._stream = open_stream(sd.InputStream, samplerate=RATE, blocksize=BLOCK, callback=callback)
        except (sd.PortAudioError, ValueError):
            return ("I can't open the microphone. Check that one is connected, and that Windows Settings, "
                    "Privacy and security, Microphone lets desktop apps use it.")
        return None

    def _close_microphone(self):
        if self._stream:
            from audio import close_stream
            close_stream(self._stream)
            self._stream = None

    def hear(self, block):
        if self._mode == "off" or self._completion:
            return
        self._last_block = time.monotonic()
        level = float(np.sqrt(np.mean(block * block)))
        is_loud = level > max(0.004, self._background * 2.5)
        in_sentence = self._mode == "active" or bool(self._audio)
        # Learn a quieter room at once, but a louder one slowly, and hardly at all from speech.
        self._background += (level - self._background) * (0.2 if level < self._background else 0.0003 if in_sentence else 0.003)
        if self._mode == "active":
            self.on_level(min(1.0, level * 12))
        self._recent.append(block)
        self._loud_blocks = self._loud_blocks + 1 if is_loud else 0
        if self._loud_blocks >= 3:
            self._had_voice = time.monotonic()
        if self._mode == "armed":
            return
        if not in_sentence:
            if self._loud_blocks >= 3:
                self._audio = list(self._recent)
                self._last_loud = time.monotonic()
                self._fresh = self._heard_speech = True
            return
        self._audio.append(block)
        if is_loud:
            self._last_loud = time.monotonic()
            self._fresh = self._heard_speech = True
        if self._closing:
            return
        if self._mode == "standby" and (self.quiet_for() > 1 or len(self._audio) * SECONDS > 30):
            self._closing = True
            self._look(final=True)
        elif self._fresh and not self._pending and (len(self._audio) - self._looked_at) * SECONDS >= 0.6:
            self._look()

    def _look(self, final=False):
        self._fresh = False
        self._looked_at = len(self._audio)
        self._pending += 1
        self._work.put((self._generation, np.concatenate(self._audio), final))

    def _heard(self, generation, text, final):
        self._pending -= 1
        if generation != self._generation:
            return
        if self._completion:
            if final:
                self._deliver(text)
        elif self._mode == "active":
            if wakeword.words(text) != wakeword.words(self._text):
                self._text = text
                self.on_text(text)
        elif self._mode == "standby" and wakeword.is_in(called := wakeword.corrected(text)):
            self._mode, self._text, self._closing = "active", text, False
            self.on_wake(called)
        elif final:
            self._reset()

    def _deliver(self, text):
        completion = self._completion
        self.stop()
        completion(text)

    def _failed(self):
        if self._completion:
            self._deliver("")

    # Worker thread

    def _recognise(self):
        try:
            from faster_whisper import WhisperModel
            model = WhisperModel(str(settings.folder / "speech"), device="cpu", compute_type="int8", local_files_only=True)
        except Exception as error:
            print("speech recognition:", error, file=sys.stderr)
            self._broken = True
            self._post(self._failed)
            return
        while True:
            generation, audio, final = self._work.get()
            text = ""
            if final or generation == self._generation:
                try:
                    # The filter removes silence, where Whisper would otherwise invent words.
                    segments, _ = model.transcribe(audio, language="en", beam_size=1, vad_filter=True, without_timestamps=True,
                                                   condition_on_previous_text=False, hotwords=f"{settings.name()}, {wakeword.silent_phrase()}")
                    text = " ".join(s.text.strip() for s in segments)
                except Exception as error:
                    print("speech recognition:", error, file=sys.stderr)
            self._post(lambda g=generation, t=text, f=final: self._heard(g, t, f))

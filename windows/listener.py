"""Turns speech into text on this PC with Whisper, either on demand or while standing by for the wake word."""
import queue, sys, threading, time
from collections import deque
import numpy as np
import log, microphones, settings, wakeword

RATE, BLOCK = 16000, 512
SECONDS = BLOCK / RATE
PROBLEM = "My speech recognition didn't load. Try again in a minute. If that doesn't help, run the installer again."


class Listener:
    def __init__(self, post):
        self._post = post  # runs a function on the main thread
        self.on_text = self.on_level = self.on_wake = self.on_interrupt = lambda value: None
        self.on_failure = lambda problem: None
        self.on_retry = lambda: None  # it may work again
        self.saying = lambda: ""  # what the assistant itself is saying
        self._mode = "off"  # off, armed (recording a moment ahead), standby, interrupting (standing by while it talks) or active
        self._stream = None
        self._completion = None
        self._generation = 0
        self._work = queue.Queue()
        self._pending = 0
        self._retry_at = 0.0  # after a failure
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
        self._talked_over = None  # what the assistant was saying when the user began, to leave out its own words

    # Main thread

    @property
    def _broken(self):
        return time.monotonic() < self._retry_at or not (settings.folder / "speech" / "model.bin").exists()

    def arm(self):
        """Starts recording a moment before listening, because opening a microphone takes a while and people talk at once."""
        if self._mode == "off" and not self._broken and not self._open_microphone():
            self._mode = "armed"

    def start(self, is_fresh=False):
        """Returns a message for the user if listening could not start. is_fresh leaves out what was heard just before."""
        is_open = self._stream and not self._completion and not self._is_stuck()
        is_fresh = is_fresh or self._mode == "interrupting"  # or its own last words could count as the reply
        before, had_voice = list(self._recent), self._had_voice
        if self._broken:
            self.stop()
            return PROBLEM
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

    def stand_by(self, is_interrupting=False):
        """Waits for the name, or also for "stop" while the assistant is talking."""
        mode = "interrupting" if is_interrupting else "standby"
        if self._mode in ("active", mode) or self._broken:
            return
        if self._mode == "off" and self._open_microphone():
            return
        self._reset()
        self._mode = mode

    def leave_standby(self):
        if self._mode in ("armed", "standby", "interrupting"):
            self.stop()

    def _is_stuck(self):
        return time.monotonic() - self._last_block > 3

    def check(self):
        """Call this every few seconds: unplugging a microphone silently ends its stream."""
        if self._retry_at > 0 and time.monotonic() >= self._retry_at:  # Whisper could not be loaded a minute ago
            self._retry_at = 0
            self.on_retry()
        if self._mode not in ("active", "standby", "interrupting") or self._completion or not self._is_stuck():
            return
        self.reopen()

    def reopen(self):
        """On the microphone that is right now, if one is open."""
        if self._mode == "off" or self._completion:
            return
        self._close_microphone()
        if self._mode != "active":
            self._reset()  # while active, keep what was said
        self._open_microphone()  # if that fails, the next check tries again

    def quiet_for(self):
        return time.monotonic() - self._last_loud

    @property
    def is_looking(self):
        """Words are still being recognised."""
        return self._pending > 0

    @property
    def is_finishing(self):
        return self._completion is not None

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
            self._stream = open_stream(sd.InputStream, pick=microphones.current, samplerate=RATE, blocksize=BLOCK, callback=callback)
        except (sd.PortAudioError, ValueError):
            return ("I can't open the microphone. Check that one is connected, and that Windows Settings, "
                    "Privacy and security, Microphone lets desktop apps use it.")
        self._work.put(None)  # Whisper gets ready while the user is still talking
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
        if self._mode == "interrupting":
            # Only the last seconds, or its own voice would keep the recogniser busy for ever.
            surplus = len(self._audio) - int(4 / SECONDS)
            if surplus > 0:
                del self._audio[:surplus]
                self._looked_at -= surplus
            if self.quiet_for() > 3:
                return self._reset()
        if is_loud:
            self._last_loud = time.monotonic()
            self._fresh = self._heard_speech = True
        if self._closing:
            return
        if self._mode == "standby" and (self.quiet_for() > 1 or len(self._audio) * SECONDS > 30):
            self._closing = True
            self._look(final=True)
        elif self._fresh and not self._pending and (len(self._audio) - self._looked_at) * SECONDS >= (0.8 if self._mode == "interrupting" else 0.6):
            self._look()

    def _look(self, final=False):
        self._fresh = False
        self._looked_at = len(self._audio)
        self._pending += 1
        self._work.put((self._generation, np.concatenate(self._audio), final))

    def _heard(self, generation, text, final):
        self._pending = max(0, self._pending - 1)  # it is 0 already if Whisper failed meanwhile
        if generation != self._generation:
            return
        if self._mode == "interrupting":
            said = self.saying()
            start = wakeword.interruption(text, said)
            if start is not None:
                self._mode, self._talked_over = "active", said
                self._text = " ".join(text.split()[start:])
                self.on_interrupt(self._text)
            return
        if self._talked_over is not None:  # each look hears its last words again
            start = wakeword.interruption(text, self._talked_over)
            text = self._text if start is None else " ".join(text.split()[start:])
        if self._completion:
            if final:
                self._deliver(text)
        elif self._mode == "active":
            if wakeword.words(text) != wakeword.words(self._text):
                self._text = text
                self.on_text(text)
        elif self._mode == "standby" and ((called := wakeword.corrected(text)) != text or wakeword.is_called(text, final)):
            self._mode, self._text, self._closing = "active", text, False
            self.on_wake(called)
        elif final:
            self._reset()

    def _deliver(self, text):
        completion = self._completion
        self.stop()
        completion(text)

    def _failed(self):
        """Whisper could not be loaded. A standing by microphone closes without a word, and tries again later."""
        was_wanted = self._mode == "active"
        self._pending, self._retry_at = 0, time.monotonic() + 60
        self.stop()
        if was_wanted:
            self.on_failure(PROBLEM)

    # Worker thread

    def _recognise(self, unused=None):
        """Whisper is large, so it is loaded when a microphone opens, and leaves after a while without work if none is open."""
        model, used = None, time.monotonic()
        while True:
            try:
                work = self._work.get(timeout=(unused or 10) if model else None)
            except queue.Empty:
                if self._mode == "off" and time.monotonic() - used >= (unused or settings.mode()["speech"]):
                    model = None
                continue
            used = time.monotonic()
            if not model:
                try:
                    from faster_whisper import WhisperModel
                    model = WhisperModel(str(settings.folder / "speech"), device="cpu", compute_type="int8", local_files_only=True)
                except Exception as error:
                    log.add("speech recognition did not load", error)
                    while not self._work.empty():
                        self._work.get()
                    self._post(self._failed)
                    continue
            if not work:
                continue
            generation, audio, final = work
            text = ""
            if final or generation == self._generation:
                try:
                    # The filter removes silence, where Whisper would otherwise invent words.
                    segments, _ = model.transcribe(audio, language="en", beam_size=1, vad_filter=True, without_timestamps=True,
                                                   condition_on_previous_text=False, hotwords=f"{settings.name()}, {wakeword.silent_phrase()}")
                    text = " ".join(s.text.strip() for s in segments)
                except Exception as error:
                    log.add("speech was not recognised", error)
            self._post(lambda g=generation, t=text, f=final: self._heard(g, t, f))


def check():
    """Whisper is there when it is needed, and only then. Neither a microphone nor the real one is used."""
    import types, weakref
    from unittest import mock
    models, is_full = [], False

    class Fake:
        def __init__(self, *_, **__):
            if is_full:
                raise MemoryError("only a test")
            models.append(weakref.ref(self))

        def transcribe(self, *_, **__):
            return [types.SimpleNamespace(text=" hello ")], None

    def until(is_true):
        end = time.monotonic() + 5
        while not is_true():
            assert time.monotonic() < end, "Whisper did not load or leave in time"
            time.sleep(0.01)
    is_there = lambda: bool(models) and models[-1]() is not None
    todo, heard, recognise = queue.Queue(), [], Listener._recognise
    with mock.patch.dict(sys.modules, faster_whisper=types.SimpleNamespace(WhisperModel=Fake)), mock.patch.object(Listener, "_recognise", lambda self: None):
        listener = Listener(todo.put)
        listener._heard = lambda *what: heard.append(what)
        threading.Thread(target=recognise, args=(listener, 0.05), daemon=True).start()
        time.sleep(0.15)
        assert not models, "Whisper loads before anyone talks"
        listener._mode = "standby"
        listener._work.put(None)
        until(is_there)
        time.sleep(0.2)
        assert is_there(), "Whisper leaves while it waits for the name"
        listener._mode = "off"
        until(lambda: not is_there())
        listener._work.put((listener._generation, np.zeros(RATE, "f4"), True))
        todo.get(timeout=5)()
        assert heard == [(listener._generation, "hello", True)] and len(models) == 2
        # If it can't load, the user hears about it, and it can still work later.
        until(lambda: not is_there())
        is_full, listener._mode, listener._pending = True, "active", 1
        listener.on_failure = heard.append
        listener._work.put((listener._generation, np.zeros(RATE, "f4"), True))
        todo.get(timeout=5)()
        listener.on_retry = lambda: heard.append("again")
        listener.check()
        assert heard[-1] == PROBLEM and listener._mode == "off" and not listener.is_looking and listener._broken
        listener._retry_at = time.monotonic()
        listener.check(), listener.check()
        assert heard[-1] == "again" and heard.count("again") == 1
        is_full = False
        listener._work.put(None)
        until(is_there)

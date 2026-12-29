"""Shows whether the microphone hears anything: opened by a click, for ten seconds at most, and only while it is on screen.
Only how loud it is reaches this place, never the sound. Nothing is recorded, kept or recognised. The same as in Sources/MicrophoneTest.swift."""
import json
import microphones

SECONDS = 10
START = "Say something. It ends by itself after ten seconds."


def verdict(levels):
    """What the loudness of some moments in a row says. It goes by the same rule as listening does, but can't tell a voice from another sound."""
    if not levels:
        return "No sound arrives from this microphone. Choose another one, or unplug it and plug it in again."
    if max(levels) <= 0.00001:
        return "The microphone is open, but completely silent. It may be muted, on the device itself or in the sound settings."
    room = sorted(levels)[len(levels) // 10]  # the quietest moments
    run = longest = 0
    for level in levels:
        run = run + 1 if level > max(0.004, room * 2.5) else 0
        longest = max(longest, run)
    if longest >= 3:
        return "I hear something, but softly. Come closer, or turn the microphone up." if max(levels) < 0.012 else "I hear something, and it's loud enough for me."
    return ("I hear only a steady noise. It would make you hard to understand." if room > 0.03 else
            "The microphone is open, but I heard nothing louder than the room. Speak while the test runs, or choose another one.")


class Test:
    def __init__(self):
        self.is_on = False
        self.may_start = lambda: False  # also ends standing by for the name: one microphone at a time
        self.on_end = lambda: None
        self._stream, self._levels, self._show = None, [], lambda level, said: None

    def start(self, post, show):
        """show(level, what to say) is called on the main thread."""
        if self.is_on:
            return
        if not self.may_start():
            return show(0.0, "I'm listening or talking right now. Try again in a moment.")
        import numpy as np
        import sounddevice as sd
        from audio import open_stream
        levels = []
        self._levels, self._show = levels, show

        def heard(level):
            if self.is_on and self._levels is levels:
                levels.append(level)
                show(min(1.0, level * 12), START)
                if len(levels) * 512 / 16000 >= SECONDS:
                    self.stop()  # even if the card is gone

        def callback(data, frames, when, status):
            level = float(np.sqrt(np.mean(data * data)))
            post(lambda: heard(level))
        try:
            self._stream = open_stream(sd.InputStream, pick=microphones.current, samplerate=16000, blocksize=512, callback=callback)
        except (sd.PortAudioError, ValueError):
            self.on_end()
            return show(0.0, "I can't open the microphone. Check that one is connected, and that Windows Settings, Privacy and security, Microphone lets desktop apps use it.")
        self.is_on = True
        show(0.0, START)

    def stop(self):
        if not self.is_on:
            return
        from audio import close_stream
        close_stream(self._stream)
        self.is_on, self._stream, levels, self._levels = False, None, self._levels, []
        self._show(0.0, verdict(levels))
        self.on_end()


now = Test()


def check():
    """With a made-up stream. No microphone is opened."""
    import sys, types
    from unittest import mock
    import numpy as np
    import audio
    test, shown, ended, made = Test(), [], [], []
    show = lambda level, said: shown.append((level, said))
    test.start(None, show)
    assert not test.is_on and "Try again" in shown[-1][1], "while Eris listens or talks"
    test.may_start, test.on_end = lambda: True, lambda: ended.append(1)
    sound = types.SimpleNamespace(InputStream=None, PortAudioError=OSError)
    with mock.patch.dict(sys.modules, sounddevice=sound), mock.patch.object(audio, "open_stream", lambda kind, pick, callback, **_: made.append(callback) or "stream"), \
            mock.patch.object(audio, "close_stream", lambda stream: made.append(stream)):
        test.start(lambda work: work(), show)
        for loud in [0.001] * 20 + [0.05] * 5:
            made[0](np.full((512, 1), loud), 512, None, None)
        assert test.is_on and round(shown[-1][0], 2) == 0.6
        test.stop()
        assert made[-1] == "stream" and not test.is_on and ended == [1] and shown[-1][1].startswith("I hear something") and not test._levels
        made[0](np.full((512, 1), 0.5), 512, None, None)  # late
        test.stop()
        assert not test._levels and ended == [1]


def check_shared(file):
    """With made-up loudness."""
    for levels, part in json.loads(file.read_text("utf-8"))["start"]["heard"]:
        said = verdict([level for level, count in levels for _ in range(count)])
        assert part in said, (levels, said)

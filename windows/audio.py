"""Opens microphone and speaker streams on whatever device is the default right now."""
import sounddevice as sd

_open = set()


def open_stream(kind, **options):
    if not _open:  # PortAudio lists devices only when it starts, so it would miss headphones connected since
        sd._terminate()
        sd._initialize()
    stream = kind(channels=1, dtype="float32", **options)
    stream.start()
    _open.add(stream)
    return stream


def close_stream(stream):
    _open.discard(stream)
    try:
        stream.close()
    except sd.PortAudioError:
        pass  # the device is already gone

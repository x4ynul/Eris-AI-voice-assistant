"""Opens microphone and speaker streams on the chosen device, or on whatever is the default right now."""
import sounddevice as sd

_open = set()


def refresh():
    if not _open:  # PortAudio lists devices only when it starts, so it would miss headphones connected since
        sd._terminate()
        sd._initialize()


def open_stream(kind, pick=lambda: None, **options):
    """pick gives the number of a device, or None. If that one doesn't open, the default does."""
    refresh()
    device = pick()
    for last in (device is None, True):
        try:
            stream = kind(channels=1, dtype="float32", device=None if last else device, **options)
            stream.start()
            break
        except (sd.PortAudioError, ValueError):
            if last:
                raise
    _open.add(stream)
    return stream


def close_stream(stream):
    _open.discard(stream)
    try:
        stream.close()
    except sd.PortAudioError:
        pass  # the device is already gone

"""Which microphone listens. Without a choice, or while the chosen one is gone, it is the one Windows uses. The same as in Sources/Microphones.swift, but Windows
gives no lasting ids here, only names."""
import re
import settings


def pick(name, among):
    """The number of the chosen one among [(number, name)], or None. Another USB port can turn "Microphone (USB Audio)" into "Microphone (2- USB Audio)"."""
    if not name:
        return None
    plain = lambda name: re.sub(r"\(\d+- ", "(", name)
    alike = [number for number, one in among if plain(one) == plain(name)]
    return next((number for number, one in among if one == name), alike[0] if len(alike) == 1 else None)


def everything():
    """Those of the sound system that is used anyway. The first of MME only stands for the one Windows uses."""
    import sounddevice as sd
    system = sd.query_hostapis(sd.default.hostapi if sd.default.hostapi >= 0 else 0)
    found = [(number, sd.query_devices(number)) for number in system["devices"]]
    return [(number, one["name"]) for number, one in found if one["max_input_channels"] > 0 and not (system["name"] == "MME" and number == system["default_input_device"])]


def current():
    """None for the one Windows uses.
    shortcut: one that comes back is used from the next time the microphone opens, after the next conversation at the latest."""
    return pick(settings.get("microphone"), everything()) if settings.get("microphone") else None


def check():
    """With a made-up list. No device is asked for or opened."""
    built_in, usb, twin = (1, "Microphone Array (Realtek)"), (2, "Microphone (USB Audio)"), (3, "Microphone (2- USB Audio)")
    assert pick("", [built_in, usb]) is None and pick(usb[1], [built_in, usb, twin]) == 2 and pick(usb[1], [built_in]) is None
    assert pick(usb[1], [built_in, twin]) == 3 and pick("Microphone (3- USB Audio)", [usb, twin]) is None, "another port, and two alike"
    import sys, types
    from unittest import mock
    import audio
    opened = []

    class Stream:
        def __init__(self, device=None, **_):
            opened.append(device)
            if device == 7:
                raise ValueError("it is gone")

        def start(self):
            pass
        close = start
    with mock.patch.object(audio, "refresh", lambda: None), mock.patch.object(audio, "_open", set()):
        for number, wanted in ((None, [None]), (3, [3]), (7, [7, None])):
            opened.clear()
            audio.open_stream(Stream, pick=lambda: number)
            assert opened == wanted, opened
    system = types.SimpleNamespace(default=types.SimpleNamespace(hostapi=0), query_hostapis=lambda number: {"name": "MME", "devices": [0, 1, 2], "default_input_device": 0},
                                   query_devices=lambda number: {"name": ("Mapper", built_in[1], "Speakers")[number], "max_input_channels": (2, 2, 0)[number]})
    with mock.patch.dict(sys.modules, sounddevice=system):
        assert everything() == [built_in]

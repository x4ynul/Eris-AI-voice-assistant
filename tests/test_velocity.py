"""Mac benchmark aggregation and offline voice protocol checks."""
from collections import defaultdict
import io
import struct
from types import SimpleNamespace
import unittest
from unittest.mock import patch
from uuid import uuid4

from velocity_bench import summary, traces, utterance


class VelocityTests(unittest.TestCase):
    def test_skips_stale_frames(self):
        old = struct.pack("<IIfII", 2, 1, 0.5, 2, 0)
        current = struct.pack("<IIfII", 3, 1, 0.2, 3, 0)
        process = SimpleNamespace(stdout=io.BytesIO(old + current))
        with patch("velocity_bench.time.perf_counter", side_effect=[1.5, 2]):
            self.assertEqual(utterance(process, 3, 1), (500, 1000))
        self.assertEqual(process.stdout.read(), b"")

    def test_summary(self):
        self.assertEqual(summary(range(1, 21)), (10.5, 19))
        rows = defaultdict(list)
        line = f"velocity {uuid4()} ms typed=0.000 routed=1.000 connect=2.000 submitted=5.000 firstText=15.000 total=20.000"
        traces(rows, ["unrelated", line, line])
        self.assertEqual(rows["typed AI / provider path to first text"], [10])
        self.assertEqual(rows["typed AI / total"], [20])

    def test_missing_and_interrupted(self):
        rows = defaultdict(list)
        base = f"velocity {uuid4()} ms endpoint=700.000 transcript=750.000 routed=800.000 localDone=805.000"
        traces(rows, [base, base + " total=810.000", f"velocity {uuid4()} ms stop=3.000 interrupted=4.000 total=4.000"])
        self.assertEqual(rows["voice quick / transcription"], [50])
        self.assertEqual(rows["voice quick / total"], [810])
        self.assertEqual(rows["stop dispatch"], [1])
        self.assertFalse(any("PCM" in label for label in rows))

    def test_retries_and_non_numeric_data(self):
        rows = defaultdict(list)
        traces(rows, [f"velocity {uuid4()} ms routed=1.000 retry=2.000 total=3.000",
                      f"velocity {uuid4()} ms routed=1.000 total=invalid"])
        self.assertFalse(rows)


if __name__ == "__main__":
    unittest.main()

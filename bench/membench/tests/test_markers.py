import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from membench.markers import MarkerError, parse_markers, phase_durations  # noqa: E402


class TestMarkers(unittest.TestCase):
    def test_pair_gives_duration_and_clean_stdout(self):
        text = ("before\n"
                "MEMBENCH execute START 1000000000\n"
                "middle\n"
                "MEMBENCH execute STOP 1500000000\n"
                "after\n")
        phases, clean = parse_markers(text)
        self.assertEqual(phases["execute"]["duration_s"], 0.5)
        self.assertEqual(clean, "before\nmiddle\nafter")
        self.assertEqual(phase_durations(phases), {"execute": 0.5})

    def test_repeated_phase_accumulates(self):
        text = ("MEMBENCH io START 0\nMEMBENCH io STOP 100000000\n"
                "MEMBENCH io START 200000000\nMEMBENCH io STOP 400000000\n")
        phases, _ = parse_markers(text)
        self.assertAlmostEqual(phases["io"]["duration_s"], 0.3)

    def test_stop_without_start_raises(self):
        with self.assertRaises(MarkerError):
            parse_markers("MEMBENCH execute STOP 5\n")

    def test_unclosed_start_raises(self):
        with self.assertRaises(MarkerError):
            parse_markers("MEMBENCH execute START 5\n")

    def test_marker_without_timestamp_tolerated(self):
        phases, _ = parse_markers("MEMBENCH boot START\nMEMBENCH boot STOP\n")
        self.assertIsNone(phases["boot"]["duration_s"])


if __name__ == "__main__":
    unittest.main()

"""Phase separation: durations parsed from a fixture's markers must
attribute the compile sleep to compile and the execute sleep to
execute — compile time never lands inside an execute number."""
import os
import subprocess
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from membench.markers import parse_markers, phase_durations  # noqa: E402

FIXTURE = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                       "..", "fixtures", "phases_fixture.py")


class TestPhaseSeparation(unittest.TestCase):
    def test_compile_and_execute_are_separate(self):
        out = subprocess.run([sys.executable, FIXTURE],
                             capture_output=True, text=True, check=True).stdout
        durations = phase_durations(parse_markers(out)[0])
        self.assertTrue(0.15 <= durations["compile"] <= 0.8,
                        durations["compile"])
        self.assertTrue(0.25 <= durations["execute"] <= 0.9,
                        durations["execute"])


if __name__ == "__main__":
    unittest.main()

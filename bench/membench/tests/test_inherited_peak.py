"""Inherited-peak regression (integration; needs a measuring box).

The unit form of smoke (b): hold 200 MiB in THIS test process, then
measure /bin/true through the executor. The recorded peak comes from
the child's cgroup peak register and must stay small — a getrusage
reading would instead report this process's own peak. On a box whose
cgroup hierarchy delegates no memory controller (hatch, found in
Phase 0) the test skips with the diagnosis as its reason; on
j.slaa.us the smoke evidence file carries the passing run.
"""
import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from membench.executor import BoxConfig, Executor  # noqa: E402

MB = 1024 * 1024


class TestInheritedPeak(unittest.TestCase):
    def test_child_peak_not_inflated_by_parent(self):
        executor = Executor(BoxConfig.hatch())
        if not executor.capability():
            self.skipTest(f"box cannot measure: {executor._diagnosis}")
        blocks, remaining = [], 200 * MB
        while remaining > 0:
            n = min(4 * MB, remaining)
            b = bytearray(n)
            for off in range(0, n, 4096):
                b[off] = 1
            blocks.append(b)
            remaining -= n
        try:
            res = executor.execute(["/bin/true"], memlimit_bytes=150 * MB,
                                   timelimit_s=60, run_id="test-inherited")
        finally:
            del blocks
        self.assertIsNotNone(res["peak_bytes"])
        self.assertLess(res["peak_bytes"], 32 * MB)


if __name__ == "__main__":
    unittest.main()

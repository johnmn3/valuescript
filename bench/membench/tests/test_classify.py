import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from membench.classify import classify  # noqa: E402

MB = 1024 * 1024


def c(**kw):
    base = dict(termination_reason=None, return_value=None, peak_bytes=None,
                memlimit_bytes=150 * MB, output_tail="")
    base.update(kw)
    return classify(**base)


class TestClassify(unittest.TestCase):
    def test_ok(self):
        self.assertEqual(c(return_value=0, peak_bytes=10 * MB), "ok")

    def test_benchexec_memory_reason(self):
        self.assertEqual(
            c(termination_reason="memory", return_value=-9,
              peak_bytes=150 * MB), "cgroup_oom")

    def test_sigkill_at_limit_without_reason(self):
        self.assertEqual(
            c(return_value=-9, peak_bytes=149 * MB), "cgroup_oom")

    def test_walltime_reason(self):
        self.assertEqual(
            c(termination_reason="walltime", return_value=-9), "timeout")

    def test_runtime_oom_text(self):
        self.assertEqual(
            c(return_value=1,
              output_tail="java.lang.OutOfMemoryError: Java heap space"),
            "runtime_oom")

    def test_wasm_trap_text(self):
        self.assertEqual(
            c(return_value=1, output_tail="Error: wasm trap: out of bounds"),
            "wasm_trap")

    def test_plain_error(self):
        self.assertEqual(c(return_value=2, output_tail="usage: ..."), "error")


if __name__ == "__main__":
    unittest.main()

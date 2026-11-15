import os
import sys
import unittest

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))

from membench.tables import mad, median, summarize  # noqa: E402


def rec(peak, wall, term="ok"):
    return {
        "workload": "binary-trees", "language": "c",
        "variant": "rules-faithful", "budget_bytes": 1000, "box": "j-slaa-us",
        "layer_a": {"peak_bytes": peak, "wall_s": wall, "termination": term},
        "output_sha256": "x" * 64,
    }


class TestTables(unittest.TestCase):
    def test_median_and_mad(self):
        self.assertEqual(median([1, 2, 3]), 2)
        self.assertEqual(mad([1, 2, 3]), 1)
        self.assertEqual(mad([5, 5, 5]), 0)

    def test_summarize_groups(self):
        rows = summarize([rec(100, 1.0), rec(110, 1.2), rec(105, 1.1),
                          rec(None, 9.9, term="cgroup_oom")])
        self.assertEqual(len(rows), 1)
        row = rows[0]
        self.assertEqual(row["runs"], 4)
        self.assertEqual(row["ok"], 3)
        self.assertEqual(row["peak_median"], 105)


if __name__ == "__main__":
    unittest.main()

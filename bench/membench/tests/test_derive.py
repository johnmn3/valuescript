"""Unit tests for membench.derive (Layer C derivations)."""

import os
import tempfile
import unittest

from membench.derive import (apply_verdicts, derive_compare, derive_lbo,
                             derive_minimums, derive_nominal, derive_sweep,
                             ok)


def rec(run_id, language, budget, x_min, peak, wall, term="ok",
        layer_b=None):
    return {
        "run_id": run_id, "workload": "binary-trees", "language": language,
        "variant": "rules-faithful", "box": "j-slaa-us",
        "budget_bytes": budget, "budget_x_min": x_min,
        "layer_a": {"peak_bytes": peak, "wall_s": wall,
                    "termination": term},
        "layer_b": layer_b or {"bytes_allocated": None, "allocations": None,
                                "live_after_settle_bytes": None},
        "output_sha256": "b" * 64,
    }


MIB = 1024 * 1024


class TestVerdicts(unittest.TestCase):
    def test_ok_consults_persisted_verdict(self):
        good = rec("g", "c", MIB, None, MIB, 1.0)
        self.assertTrue(ok(good))  # no verdict: termination fallback
        lying = rec("l", "c", MIB, None, MIB, 1.0)
        lying["result"] = {"ok": False, "clean_sha256": "0" * 64}
        self.assertFalse(ok(lying))  # terminated ok, wrong output

    def test_apply_verdicts_from_companion_file(self):
        import json as _json
        recs = [rec("k1", "c", MIB, None, MIB, 1.0)]
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "v.jsonl")
            with open(path, "w") as fh:
                fh.write(_json.dumps({"run_id": "k1", "ok": False,
                                      "clean_sha256": "0" * 64}) + "\n")
            apply_verdicts(recs, [path])
        self.assertFalse(ok(recs[0]))


class TestMinimums(unittest.TestCase):
    def test_confirmed_and_band(self):
        recs = ([rec(f"a{i}", "c", 300 * MIB, None, 250 * MIB, 10.0)
                 for i in range(3)]
                + [rec("a9", "c", 299 * MIB, None, 299 * MIB, 1.0,
                       term="cgroup_oom")]
                + [rec(f"b{i}", "rust", 100 * MIB, None, 90 * MIB, 5.0)
                   for i in range(3)])
        rows = {r["language"]: r for r in derive_minimums(recs)}
        self.assertEqual(rows["c"]["minimum_bytes"], 300 * MIB)
        self.assertEqual(rows["c"]["largest_failing_bytes"], 299 * MIB)
        self.assertEqual(rows["rust"]["minimum_bytes"], 100 * MIB)
        self.assertIsNone(rows["rust"]["largest_failing_bytes"])

    def test_unconfirmed(self):
        recs = [rec("a0", "c", 300 * MIB, None, 250 * MIB, 10.0)]
        rows = derive_minimums(recs)
        self.assertIsNone(rows[0]["minimum_bytes"])


class TestSweepLbo(unittest.TestCase):
    def setUp(self):
        self.recs = (
            [rec(f"c{i}", "c", 300 * MIB, 1.0, 250 * MIB, 10.0)
             for i in range(3)]
            + [rec(f"c9{i}", "c", 600 * MIB, 2.0, 250 * MIB, 8.0)
               for i in range(3)]
            + [rec(f"j{i}", "java", 900 * MIB, 1.0, 800 * MIB, 20.0)
               for i in range(3)])

    def test_sweep_rows(self):
        rows = derive_sweep(self.recs)
        self.assertEqual(len(rows), 3)
        crow = [r for r in rows if r["language"] == "c"
                and r["x_min"] == 1.0][0]
        self.assertEqual(crow["peak_median"], 250 * MIB)
        self.assertEqual(crow["ok"], 3)

    def test_lbo_ratios(self):
        rows = {(r["language"], r["x_min"]): r
                for r in derive_lbo(self.recs)}
        # cheapest config overall is c at 2x (8.0 s) -> baseline
        self.assertAlmostEqual(rows[("c", 2.0)]["lbo_ratio"], 1.0)
        self.assertAlmostEqual(rows[("c", 1.0)]["lbo_ratio"], 10.0 / 8.0)
        self.assertAlmostEqual(rows[("java", 1.0)]["lbo_ratio"], 20.0 / 8.0)


class TestNominal(unittest.TestCase):
    def test_turnover_and_leakage(self):
        lb = {"bytes_allocated": 1000 * MIB, "allocations": 1000,
              "live_after_settle_bytes": 40 * MIB}
        recs = [rec(f"n{i}", "c", 1024 * MIB, None, 250 * MIB, 12.0,
                    layer_b=lb) for i in range(3)]
        with tempfile.TemporaryDirectory() as tmp:
            with open(os.path.join(tmp, "n0.stdout.txt"), "w") as fh:
                for i in range(1, 11):
                    live = 100 if i == 1 else (130 if i == 10 else 110)
                    fh.write(f"MBITER i={i} wall_ns=1000000000 "
                             f"live_bytes={live} alloc_bytes={i * 1000} "
                             f"allocations={i * 10}\n")
            rows = derive_nominal(recs, tmp, minimum_bytes=200 * MIB)
        self.assertEqual(len(rows), 1)
        row = rows[0]
        self.assertAlmostEqual(row["turnover"], 1000 * MIB / (200 * MIB))
        self.assertAlmostEqual(row["avg_alloc_bytes"], 1000 * MIB / 1000)
        self.assertAlmostEqual(row["live_pct_of_minimum"], 20.0)
        self.assertEqual(row["leakage_iter10_median_bytes"], 30)
        self.assertIn("latency_iter", row)
        self.assertAlmostEqual(row["live_byte_seconds_median"],
                               sum([100] + [110] * 8 + [130]))


class TestCompare(unittest.TestCase):
    def test_compare(self):
        recs = ([rec(f"c{i}", "c", 300 * MIB, 1.0, 250 * MIB, 10.0)
                 for i in range(5)]
                + [rec(f"j{i}", "java", 300 * MIB, 1.0, 800 * MIB, 10.0)
                   for i in range(5)])
        res = derive_compare(recs, workload="binary-trees", lang_a="c",
                             lang_b="java", metric="peak_bytes", x_min=1.0)
        self.assertEqual(res["prob_superiority"], 0.0)
        self.assertEqual(res["a_median"], 250 * MIB)
        self.assertEqual(len(res["a_records"]), 5)


if __name__ == "__main__":
    unittest.main()

class TestMinimumsCfmPreference(unittest.TestCase):
    def test_cfm_beats_pooled_passes(self):
        # Band column: intermittent passes below the certified point
        # must not lower the reported minimum.
        recs = ([rec(f"p{i}", "node", 660 * MIB, None, 390 * MIB, 9.0)
                 for i in range(4)]
                + [rec("p9", "node", 660 * MIB, None, 660 * MIB, 1.0,
                       term="cgroup_oom")]
                + [rec(f"x-cfm0{i}", "node", 665 * MIB, None, 400 * MIB, 9.5)
                   for i in range(3)])
        rows = derive_minimums(recs)
        self.assertEqual(rows[0]["minimum_bytes"], 665 * MIB)

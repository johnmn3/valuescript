"""Unit tests for membench.stats (Layer C statistics)."""

import unittest

from membench.stats import (latency_summary, mad, mann_whitney_u, median,
                            metered_latency, percentile)


class TestMedianMad(unittest.TestCase):
    def test_median_mad(self):
        self.assertEqual(median([1, 2, 3, 4]), 2.5)
        self.assertEqual(mad([1, 2, 3, 4]), 1.0)
        self.assertIsNone(mad([]))

    def test_percentile(self):
        xs = list(range(1, 11))
        self.assertAlmostEqual(percentile(xs, 50), 5.5)
        self.assertAlmostEqual(percentile(xs, 95), 9.55)
        self.assertEqual(percentile([7], 99), 7.0)
        self.assertIsNone(percentile([], 50))


class TestMannWhitney(unittest.TestCase):
    def test_separated_samples(self):
        r = mann_whitney_u([1, 2, 3], [4, 5, 6])
        self.assertEqual(r["u_a"], 0)
        self.assertEqual(r["u_b"], 9)
        self.assertEqual(r["prob_superiority"], 0.0)
        self.assertEqual(r["rank_biserial"], -1.0)
        self.assertLess(r["p_two_sided"], 0.1)

    def test_identical_samples(self):
        r = mann_whitney_u([1, 2], [1, 2])
        self.assertEqual(r["u_a"], 2)
        self.assertEqual(r["prob_superiority"], 0.5)
        self.assertEqual(r["rank_biserial"], 0.0)

    def test_ties(self):
        # combined 1,2,2,2,3: ranks 1, 3, 3, 3, 5 -> R_a = 1+3+3 = 7,
        # u_a = 7 - 3*4/2 = 1, u_b = 3*2 - 1 = 5
        r = mann_whitney_u([1, 2, 2], [2, 3])
        self.assertEqual(r["u_a"], 1)
        self.assertEqual(r["u_b"], 5)
        self.assertAlmostEqual(r["prob_superiority"], 1 / 6)

    def test_empty_raises(self):
        with self.assertRaises(ValueError):
            mann_whitney_u([], [1])


class TestLatency(unittest.TestCase):
    def test_summary(self):
        s = latency_summary([0.1, 0.2, 0.3, 0.4])
        self.assertEqual(s["n"], 4)
        self.assertAlmostEqual(s["p50"], 0.25)
        self.assertAlmostEqual(s["max"], 0.4)
        self.assertEqual(latency_summary([])["n"], 0)

    def test_metered_flat(self):
        self.assertEqual(metered_latency([0.05] * 10), [0.05] * 10)

    def test_metered_spike_propagates_within_window(self):
        durs = [0.01] * 5 + [0.30] + [0.01] * 20
        m = metered_latency(durs, window_s=0.1)
        # the spike's own metered value is the spike
        self.assertEqual(m[5], 0.30)
        # iterations completing within 100 ms after the spike still see it
        self.assertEqual(m[6], 0.30)
        # far past the window it is gone (spike completes at ~0.35;
        # iteration 24 completes at ~0.54 -> window (0.44, 0.54])
        self.assertEqual(m[24], 0.01)


if __name__ == "__main__":
    unittest.main()

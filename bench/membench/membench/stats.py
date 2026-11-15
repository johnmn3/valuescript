"""Statistics for the pilot and the matrix (plan sections 4.3, 4.4).

Pure stdlib: median +/- MAD (kostya style, same definitions as
tables.py so numbers agree across the harness), percentiles,
Mann-Whitney U for language comparisons (Sightglass style), and the
DaCapo-Chopin metered-latency series. No scipy: rank statistics with
tie correction and the normal approximation are implemented here and
unit-tested against hand-computed values.
"""

from __future__ import annotations

import math
import statistics


def median(xs):
    return statistics.median(xs)


def mad(xs):
    """Median absolute deviation from the median (unscaled)."""
    if not xs:
        return None
    med = statistics.median(xs)
    return statistics.median([abs(x - med) for x in xs])


def percentile(xs, p):
    """p-th percentile (0..100), linear interpolation between closest
    ranks (the numpy 'linear' convention)."""
    if not xs:
        return None
    if len(xs) == 1:
        return float(xs[0])
    s = sorted(xs)
    rank = (p / 100.0) * (len(s) - 1)
    lo = math.floor(rank)
    hi = math.ceil(rank)
    if lo == hi:
        return float(s[int(rank)])
    frac = rank - lo
    return float(s[lo] * (1 - frac) + s[hi] * frac)


def _norm_cdf(z):
    return 0.5 * (1.0 + math.erf(z / math.sqrt(2.0)))


def mann_whitney_u(a, b):
    """Mann-Whitney U of samples a and b.

    Returns a dict: u_a (U statistic for a), u_b, z (tie-corrected,
    continuity-corrected normal approximation), p_two_sided,
    prob_superiority = P(a > b) + 0.5*P(a == b) = u_a / (na*nb),
    rank_biserial = 2*prob_superiority - 1.
    """
    a = list(a)
    b = list(b)
    na, nb = len(a), len(b)
    if na == 0 or nb == 0:
        raise ValueError("mann_whitney_u needs two non-empty samples")
    combined = [(x, 0) for x in a] + [(x, 1) for x in b]
    combined.sort(key=lambda t: t[0])
    # average ranks (1-based), tie-aware
    ranks = [0.0] * len(combined)
    tie_sizes = []
    i = 0
    while i < len(combined):
        j = i
        while j + 1 < len(combined) and combined[j + 1][0] == combined[i][0]:
            j += 1
        avg_rank = (i + j) / 2.0 + 1.0
        for k in range(i, j + 1):
            ranks[k] = avg_rank
        if j > i:
            tie_sizes.append(j - i + 1)
        i = j + 1
    r_a = sum(r for r, (_, g) in zip(ranks, combined) if g == 0)
    u_a = r_a - na * (na + 1) / 2.0
    u_b = na * nb - u_a
    mean_u = na * nb / 2.0
    n = na + nb
    tie_term = sum(t ** 3 - t for t in tie_sizes)
    var = (na * nb / 12.0) * ((n + 1) - tie_term / (n * (n - 1))) if n > 1 else 0.0
    if var <= 0:
        z, p = 0.0, 1.0
    else:
        diff = u_a - mean_u
        cc = 0.5 if diff > 0 else (-0.5 if diff < 0 else 0.0)
        z = (diff - cc) / math.sqrt(var)
        p = 2.0 * (1.0 - _norm_cdf(abs(z)))
        p = min(1.0, max(0.0, p))
    ps = u_a / (na * nb)
    return {
        "u_a": u_a,
        "u_b": u_b,
        "z": z,
        "p_two_sided": p,
        "prob_superiority": ps,
        "rank_biserial": 2.0 * ps - 1.0,
        "n_a": na,
        "n_b": nb,
    }


def latency_summary(durations_s):
    """p50/p95/p99/max of a duration series (seconds)."""
    if not durations_s:
        return {"p50": None, "p95": None, "p99": None, "max": None, "n": 0}
    return {
        "p50": percentile(durations_s, 50),
        "p95": percentile(durations_s, 95),
        "p99": percentile(durations_s, 99),
        "max": float(max(durations_s)),
        "n": len(durations_s),
    }


def metered_latency(durations_s, window_s=0.1):
    """DaCapo-Chopin metered latency series.

    Iterations are assumed sequential (iteration i+1 starts when i
    completes), so completion times are cumulative sums of durations.
    The metered value at each completion is the maximum duration among
    iterations completing in the trailing window (t - window, t].
    Returns the metered series (one value per iteration).
    """
    ends = []
    t = 0.0
    for d in durations_s:
        t += d
        ends.append(t)
    out = []
    start = 0
    for i, end in enumerate(ends):
        while start < i and ends[start] <= end - window_s:
            start += 1
        out.append(max(durations_s[start:i + 1]))
    return out

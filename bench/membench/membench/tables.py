"""Derived-table builder: JSONL records -> median +/- MAD summary table.

Derived tables are generated from raw records by code, never typed by
hand (plan section 6, Phase 7 discipline, applied from the first cell).
"""

from __future__ import annotations

import argparse
import json
import statistics
import sys


def median(xs):
    return statistics.median(xs)


def mad(xs):
    """Median absolute deviation from the median."""
    if not xs:
        return None
    med = statistics.median(xs)
    return statistics.median([abs(x - med) for x in xs])


def summarize(records):
    """Group records into summary rows (dicts), sorted for stable output."""
    groups: dict[tuple, list] = {}
    for rec in records:
        key = (
            rec["workload"], rec["language"], rec["variant"],
            rec["budget_bytes"], rec["box"],
        )
        groups.setdefault(key, []).append(rec)
    rows = []
    for key in sorted(groups, key=lambda k: (k[0], k[1], k[4], k[3] or 0)):
        recs = groups[key]
        peaks = [r["layer_a"]["peak_bytes"] for r in recs
                 if r["layer_a"]["peak_bytes"] is not None]
        walls = [r["layer_a"]["wall_s"] for r in recs
                 if r["layer_a"]["wall_s"] is not None]
        rows.append({
            "workload": key[0], "language": key[1], "variant": key[2],
            "budget_bytes": key[3], "box": key[4],
            "runs": len(recs),
            "ok": sum(1 for r in recs if r["layer_a"]["termination"] == "ok"),
            "peak_median": median(peaks) if peaks else None,
            "peak_mad": mad(peaks) if peaks else None,
            "wall_median_s": median(walls) if walls else None,
            "wall_mad_s": mad(walls) if walls else None,
            "output_sha256s": sorted({r["output_sha256"] for r in recs}),
        })
    return rows


def render_markdown(rows) -> str:
    def mib(v):
        return "—" if v is None else f"{v / 1048576:.1f}"

    def sec(v):
        return "—" if v is None else f"{v:.3f}"

    lines = [
        "| workload | language | variant | box | budget (MiB) | runs | ok "
        "| peak median (MiB) | peak MAD (MiB) | wall median (s) | wall MAD (s) |",
        "|---|---|---|---|---|---|---|---|---|---|---|",
    ]
    for r in rows:
        lines.append(
            f"| {r['workload']} | {r['language']} | {r['variant']} | {r['box']} "
            f"| {mib(r['budget_bytes'])} | {r['runs']} | {r['ok']} "
            f"| {mib(r['peak_median'])} | {mib(r['peak_mad'])} "
            f"| {sec(r['wall_median_s'])} | {sec(r['wall_mad_s'])} |"
        )
    return "\n".join(lines) + "\n"


def load_jsonl(path):
    with open(path) as fh:
        return [json.loads(line) for line in fh if line.strip()]


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("jsonl")
    ap.add_argument("--out", help="write the markdown table here (default stdout)")
    args = ap.parse_args(argv)
    table = render_markdown(summarize(load_jsonl(args.jsonl)))
    if args.out:
        with open(args.out, "w") as fh:
            fh.write(table)
    else:
        sys.stdout.write(table)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

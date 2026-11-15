"""Layer C derivations: records + sidecars -> chapter data products.

Every number printed by this module is computed from raw section-4.4
records and cites their run_ids — no record id, no number (plan 4.4).
Subcommands print markdown tables to stdout and optionally write CSV:

  minimums  per-cell confirmed minimum budget + fuzz band, read back
            from the records alone (smallest budget with >= 3 ok runs;
            largest smaller budget with a non-ok run is the band edge)
  sweep     peak/wall median +/- MAD per (cell, budget_x_min)
  nominal   Layer B statistics from instrumented runs: allocation
            totals, turnover vs a known minimum, average allocation
            size, live-after-settle; plus per-iteration series from
            MBITER sidecar lines: leakage at iteration 10, latency
            percentiles, metered (100 ms) latency, live-byte-seconds
  lbo       reclamation-cost ratios (plan 4.3): every configuration's
            median wall as a ratio to the cheapest configuration
  compare   Mann-Whitney U between two languages on one metric
"""

from __future__ import annotations

import argparse
import csv
import io
import json
import os
import statistics
import sys

from .stats import latency_summary, mad, mann_whitney_u, median, metered_latency


def load_jsonl(paths):
    recs = []
    for path in paths:
        with open(path) as fh:
            for line in fh:
                if line.strip():
                    recs.append(json.loads(line))
    return recs


def cell_key(rec):
    return (rec["workload"], rec["language"], rec["variant"], rec["box"])


def ok(rec):
    """A run counts as passing iff it terminated ok AND, when the
    record carries a persisted result verdict (pilot runs; proposed
    schema v1.1), the result checksum matched. Lane A records carry
    no verdict and fall back to termination alone."""
    if rec["layer_a"]["termination"] != "ok":
        return False
    verdict = rec.get("result")
    if isinstance(verdict, dict) and "ok" in verdict:
        return bool(verdict["ok"])
    return True


def apply_verdicts(records, verdict_paths):
    """Inject `result` verdicts from companion .verdicts.jsonl files
    ({run_id, ok, clean_sha256}) into records that lack one — used
    for pilot records banked before the in-record verdict landed;
    the verdicts there are recomputed from the banked stdout
    sidecars, the primary evidence."""
    verdicts = {}
    for path in verdict_paths or []:
        with open(path) as fh:
            for line in fh:
                if line.strip():
                    v = json.loads(line)
                    verdicts[v["run_id"]] = v
    for rec in records:
        if "result" not in rec and rec["run_id"] in verdicts:
            v = verdicts[rec["run_id"]]
            rec["result"] = {"ok": bool(v["ok"]),
                             "clean_sha256": v.get("clean_sha256")}
    return records


def fmt_mib(v):
    return "—" if v is None else f"{v / 1048576:.2f}"


def fmt_med_mad(vals, scale=1.0, digits=3):
    if not vals:
        return "—"
    return f"{median(vals) / scale:.{digits}f} ± {mad(vals) / scale:.{digits}f}"


# ------------------------------------------------------------------------
# minimums

def derive_minimums(records):
    rows = []
    cells = {}
    for rec in records:
        cells.setdefault(cell_key(rec), []).append(rec)
    for key in sorted(cells):
        recs = cells[key]
        ok_by_budget: dict[int, int] = {}
        cfm_ok_by_budget: dict[int, int] = {}
        fail_budgets = set()
        fail_at_budget = set()
        for rec in recs:
            b = rec["budget_bytes"]
            if b is None:
                continue
            if ok(rec):
                ok_by_budget[b] = ok_by_budget.get(b, 0) + 1
                # The certified minimum is the search campaign's own
                # confirmation event: runs tagged cfm* in the run_id.
                # A pooled >=3-pass rule would report lower budgets
                # for band columns (managed runtimes pass
                # intermittently below the certified point), which
                # contradicts the campaign record; prefer cfm.
                tail = rec["run_id"].rsplit("-", 1)[-1]
                if tail.rstrip("0123456789") == "cfm":
                    cfm_ok_by_budget[b] = cfm_ok_by_budget.get(b, 0) + 1
            else:
                fail_budgets.add(b)
                fail_at_budget.add(b)
        certified = [b for b, n in cfm_ok_by_budget.items() if n >= 3]
        if certified:
            minimum = min(certified)
        else:
            # Fallback (manually confirmed cells carry no cfm runs):
            # smallest budget with >=3 passes and no pooled failure.
            confirmed = [b for b, n in ok_by_budget.items()
                         if n >= 3 and b not in fail_at_budget]
            minimum = min(confirmed) if confirmed else None
        band = None
        if minimum is not None:
            below = [b for b in fail_budgets if b < minimum]
            band = max(below) if below else None
        rows.append({
            "workload": key[0], "language": key[1], "variant": key[2],
            "box": key[3], "minimum_bytes": minimum,
            "largest_failing_bytes": band,
            "records": [r["run_id"] for r in recs],
        })
    return rows


def render_minimums(rows):
    lines = [
        "| workload | language | variant | minimum (MiB) | largest failing (MiB) | records |",
        "|---|---|---|---|---|---|",
    ]
    for r in rows:
        lines.append(
            f"| {r['workload']} | {r['language']} | {r['variant']} "
            f"| {fmt_mib(r['minimum_bytes'])} | {fmt_mib(r['largest_failing_bytes'])} "
            f"| {', '.join(r['records'])} |")
    return "\n".join(lines) + "\n"


# ------------------------------------------------------------------------
# sweep

def derive_sweep(records):
    groups: dict[tuple, list] = {}
    for rec in records:
        if rec["budget_x_min"] is None:
            continue
        key = cell_key(rec) + (rec["budget_x_min"], rec["budget_bytes"])
        groups.setdefault(key, []).append(rec)
    rows = []
    for key in sorted(groups, key=lambda k: (k[0], k[1], k[4])):
        recs = groups[key]
        oks = [r for r in recs if ok(r)]
        peaks = [r["layer_a"]["peak_bytes"] for r in oks
                 if r["layer_a"]["peak_bytes"] is not None]
        walls = [r["layer_a"]["wall_s"] for r in oks]
        rows.append({
            "workload": key[0], "language": key[1], "variant": key[2],
            "box": key[3], "x_min": key[4], "budget_bytes": key[5],
            "runs": len(recs), "ok": len(oks),
            "peak_median": median(peaks) if peaks else None,
            "peak_mad": mad(peaks) if peaks else None,
            "wall_median": median(walls) if walls else None,
            "wall_mad": mad(walls) if walls else None,
            "records": [r["run_id"] for r in recs],
        })
    return rows


def render_sweep(rows):
    lines = [
        "| workload | language | x minimum | budget (MiB) | runs | ok "
        "| peak median ± MAD (MiB) | wall median ± MAD (s) | records |",
        "|---|---|---|---|---|---|---|---|---|",
    ]
    for r in rows:
        wall = ("—" if r["wall_median"] is None
                else f"{r['wall_median']:.3f} ± {r['wall_mad']:.3f}")
        lines.append(
            f"| {r['workload']} | {r['language']} | {r['x_min']} "
            f"| {fmt_mib(r['budget_bytes'])} | {r['runs']} | {r['ok']} "
            f"| {fmt_mib(r['peak_median'])} ± {fmt_mib(r['peak_mad'])} "
            f"| {wall} | {', '.join(r['records'])} |")
    return "\n".join(lines) + "\n"


def rows_to_csv(rows, fields):
    buf = io.StringIO()
    w = csv.DictWriter(buf, fieldnames=fields, extrasaction="ignore")
    w.writeheader()
    for r in rows:
        row = dict(r)
        if "records" in row:
            row["records"] = " ".join(row["records"])
        w.writerow(row)
    return buf.getvalue()


# ------------------------------------------------------------------------
# nominal + iteration series

def parse_mbiter(sidecar_dir, run_id):
    """MBITER lines from a run's stdout sidecar -> list of dicts."""
    path = os.path.join(sidecar_dir, f"{run_id}.stdout.txt")
    out = []
    try:
        with open(path) as fh:
            text = fh.read()
    except OSError:
        return out
    for ln in text.splitlines():
        if ln.startswith("MBITER "):
            d = {}
            for tok in ln[7:].split():
                if "=" in tok:
                    k, v = tok.split("=", 1)
                    try:
                        d[k] = int(v)
                    except ValueError:
                        pass
            if "i" in d:
                out.append(d)
    out.sort(key=lambda d: d["i"])
    return out


def derive_nominal(records, sidecar_dir, minimum_bytes=None):
    cells: dict[tuple, list] = {}
    for rec in records:
        if ok(rec):
            cells.setdefault(cell_key(rec), []).append(rec)
    rows = []
    for key in sorted(cells):
        recs = cells[key]
        # Single-pass runs (no >=10-entry MBITER series in their
        # sidecar) carry the per-pass Layer B totals; iterative runs'
        # MBLB is cumulative over all iterations and must not pollute
        # the per-pass medians. Iterative runs feed leakage/latency.
        iters_by_run = {r["run_id"]: parse_mbiter(sidecar_dir, r["run_id"])
                        for r in recs}
        single = [r for r in recs if len(iters_by_run[r["run_id"]]) < 10]
        allocated = [r["layer_b"]["bytes_allocated"] for r in single
                     if r["layer_b"]["bytes_allocated"] is not None]
        allocs = [r["layer_b"]["allocations"] for r in single
                  if r["layer_b"]["allocations"] is not None]
        live = [r["layer_b"]["live_after_settle_bytes"] for r in single
                if r["layer_b"]["live_after_settle_bytes"] is not None]
        row = {
            "workload": key[0], "language": key[1], "variant": key[2],
            "box": key[3], "runs": len(recs),
            "bytes_allocated_median": median(allocated) if allocated else None,
            "allocations_median": median(allocs) if allocs else None,
            "live_after_settle_median": median(live) if live else None,
            "records": [r["run_id"] for r in recs],
        }
        if allocated and allocs and median(allocs):
            row["avg_alloc_bytes"] = median(allocated) / median(allocs)
        if allocated and minimum_bytes:
            row["turnover"] = median(allocated) / minimum_bytes
        if live and minimum_bytes:
            row["live_pct_of_minimum"] = 100.0 * median(live) / minimum_bytes
        # iteration series (from sidecars of this cell's runs)
        leak, lat, met, lbs = [], [], [], []
        for r in recs:
            iters = iters_by_run[r["run_id"]]
            if len(iters) >= 10:
                by_i = {d["i"]: d for d in iters}
                if 1 in by_i and 10 in by_i and "live_bytes" in by_i[1]:
                    leak.append(by_i[10]["live_bytes"] - by_i[1]["live_bytes"])
            if iters and "wall_ns" in iters[0]:
                durs = [d["wall_ns"] / 1e9 for d in iters]
                lat.append(latency_summary(durs))
                met.append(latency_summary(metered_latency(durs)))
                if "live_bytes" in iters[0]:
                    lbs.append(sum(d["live_bytes"] * d["wall_ns"] / 1e9
                                   for d in iters))
        if leak:
            row["leakage_iter10_median_bytes"] = median(leak)
        if lat:
            row["latency_iter"] = {
                k: median([s[k] for s in lat if s[k] is not None])
                for k in ("p50", "p95", "p99", "max")
            }
            row["latency_metered100ms"] = {
                k: median([s[k] for s in met if s[k] is not None])
                for k in ("p50", "p95", "p99", "max")
            }
        if lbs:
            row["live_byte_seconds_median"] = median(lbs)
        rows.append(row)
    return rows


def render_nominal(rows):
    lines = [
        "| workload | language | runs | allocated median (MiB) | allocations median "
        "| avg alloc (B) | live-after-settle median (MiB) | turnover | live % of minimum "
        "| leakage@10 median (B) | records |",
        "|---|---|---|---|---|---|---|---|---|---|---|",
    ]
    for r in rows:
        def f(v, digits=2):
            return "—" if v is None else f"{v:.{digits}f}"
        lines.append(
            f"| {r['workload']} | {r['language']} | {r['runs']} "
            f"| {fmt_mib(r['bytes_allocated_median'])} "
            f"| {r['allocations_median'] if r['allocations_median'] is not None else '—'} "
            f"| {f(r.get('avg_alloc_bytes'))} "
            f"| {fmt_mib(r['live_after_settle_median'])} "
            f"| {f(r.get('turnover'))} "
            f"| {f(r.get('live_pct_of_minimum'), 1)} "
            f"| {r.get('leakage_iter10_median_bytes', '—')} "
            f"| {', '.join(r['records'])} |")
        if "latency_iter" in r:
            li, lm = r["latency_iter"], r["latency_metered100ms"]
            lines.append(
                f"| latency (per-iteration, s) | {r['language']} | p50 {li['p50']:.4f} "
                f"| p95 {li['p95']:.4f} | p99 {li['p99']:.4f} | max {li['max']:.4f} "
                f"| metered-100ms p50 {lm['p50']:.4f} | p95 {lm['p95']:.4f} "
                f"| p99 {lm['p99']:.4f} | max {lm['max']:.4f} | |")
    return "\n".join(lines) + "\n"


# ------------------------------------------------------------------------
# lbo

def derive_lbo(records):
    """Per workload: each (language, x_min) config's median wall (ok
    runs) as a ratio to the cheapest config's median wall."""
    by_workload: dict[str, list] = {}
    for row in derive_sweep(records):
        if row["wall_median"] is not None and row["ok"] >= 1:
            by_workload.setdefault(row["workload"], []).append(row)
    out = []
    for workload in sorted(by_workload):
        rows = by_workload[workload]
        baseline = min(r["wall_median"] for r in rows)
        for r in rows:
            out.append({
                "workload": workload, "language": r["language"],
                "x_min": r["x_min"], "wall_median": r["wall_median"],
                "baseline_wall": baseline,
                "lbo_ratio": r["wall_median"] / baseline,
                "records": r["records"],
            })
    return out


def render_lbo(rows):
    lines = [
        "| workload | language | x minimum | wall median (s) | baseline (s) | ratio | records |",
        "|---|---|---|---|---|---|---|",
    ]
    for r in rows:
        lines.append(
            f"| {r['workload']} | {r['language']} | {r['x_min']} "
            f"| {r['wall_median']:.3f} | {r['baseline_wall']:.3f} "
            f"| {r['lbo_ratio']:.3f} | {', '.join(r['records'])} |")
    return "\n".join(lines) + "\n"


# ------------------------------------------------------------------------
# compare

def derive_compare(records, *, workload, lang_a, lang_b, metric, x_min=None):
    def sample(lang):
        vals, ids = [], []
        for rec in records:
            if rec["workload"] != workload or rec["language"] != lang:
                continue
            if x_min is not None and rec["budget_x_min"] != x_min:
                continue
            if not ok(rec):
                continue
            v = (rec["layer_a"]["peak_bytes"] if metric == "peak_bytes"
                 else rec["layer_a"]["wall_s"])
            if v is not None:
                vals.append(v)
                ids.append(rec["run_id"])
        return vals, ids
    a, ids_a = sample(lang_a)
    b, ids_b = sample(lang_b)
    if not a or not b:
        raise SystemExit(
            f"compare: empty sample (a={len(a)}, b={len(b)}) for "
            f"{workload} {metric} x_min={x_min}")
    res = mann_whitney_u(a, b)
    res.update({
        "workload": workload, "metric": metric, "x_min": x_min,
        "a": lang_a, "b": lang_b,
        "a_median": median(a), "a_mad": mad(a), "a_records": ids_a,
        "b_median": median(b), "b_mad": mad(b), "b_records": ids_b,
    })
    return res


# ------------------------------------------------------------------------
# CLI

def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="mode", required=True)
    for name in ("minimums", "sweep", "nominal", "lbo"):
        p = sub.add_parser(name)
        p.add_argument("jsonl", nargs="+")
        p.add_argument("--csv")
        p.add_argument("--verdicts", action="append", default=[])
        if name == "nominal":
            p.add_argument("--sidecar-dir", required=True)
            p.add_argument("--minimum", type=int)
    p_cmp = sub.add_parser("compare")
    p_cmp.add_argument("jsonl", nargs="+")
    p_cmp.add_argument("--workload", required=True)
    p_cmp.add_argument("--a", required=True)
    p_cmp.add_argument("--b", required=True)
    p_cmp.add_argument("--metric", choices=["peak_bytes", "wall_s"],
                       default="peak_bytes")
    p_cmp.add_argument("--x-min", type=float)
    args = ap.parse_args(argv)
    records = load_jsonl(args.jsonl)
    if getattr(args, "verdicts", None):
        records = apply_verdicts(records, args.verdicts)

    if args.mode == "minimums":
        rows = derive_minimums(records)
        sys.stdout.write(render_minimums(rows))
        fields = ["workload", "language", "variant", "box", "minimum_bytes",
                  "largest_failing_bytes", "records"]
    elif args.mode == "sweep":
        rows = derive_sweep(records)
        sys.stdout.write(render_sweep(rows))
        fields = ["workload", "language", "variant", "box", "x_min",
                  "budget_bytes", "runs", "ok", "peak_median", "peak_mad",
                  "wall_median", "wall_mad", "records"]
    elif args.mode == "nominal":
        rows = derive_nominal(records, args.sidecar_dir,
                              minimum_bytes=args.minimum)
        sys.stdout.write(render_nominal(rows))
        fields = ["workload", "language", "variant", "box", "runs",
                  "bytes_allocated_median", "allocations_median",
                  "avg_alloc_bytes", "live_after_settle_median", "turnover",
                  "live_pct_of_minimum", "leakage_iter10_median_bytes",
                  "live_byte_seconds_median", "records"]
        for r in rows:
            r.pop("latency_iter", None)
            r.pop("latency_metered100ms", None)
    elif args.mode == "lbo":
        rows = derive_lbo(records)
        sys.stdout.write(render_lbo(rows))
        fields = ["workload", "language", "x_min", "wall_median",
                  "baseline_wall", "lbo_ratio", "records"]
    elif args.mode == "compare":
        res = derive_compare(
            records, workload=args.workload, lang_a=args.a, lang_b=args.b,
            metric=args.metric, x_min=args.x_min)
        print(json.dumps(res, indent=1, default=str))
        return 0
    if getattr(args, "csv", None):
        with open(args.csv, "w") as fh:
            fh.write(rows_to_csv(rows, fields))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

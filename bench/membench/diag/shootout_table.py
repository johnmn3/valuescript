#!/usr/bin/env python3
"""shootout_table.py — render shootout.py / diag.py JSONL records as markdown. Every cell comes from the records:
peak = the MEDIAN peak_rss_mib over the cell's reps, wall = the MIN wall_s; a cell whose output did not match the C
oracle on every rep is marked with `!`, a trap/timeout/error with its termination word; a language the box lacked
reads `n/a`. No number in here is typed by hand.

  shootout_table.py <shootout.jsonl> [--langs c,rust,go,java,node,clojure,vs] [--wall]
  shootout_table.py --diag before.jsonl now.jsonl ...      # one column per diag label (VS rows only)
"""
import argparse, json, statistics, sys

def load(path):
    return [json.loads(l) for l in open(path) if l.strip()]

def cell(recs):
    runs = [r for r in recs if "peak_rss_mib" in r]
    if not runs:
        st = {r.get("stage") for r in recs}
        if "toolchain-unavailable" in st: return "n/a", "n/a"
        if "no-port" in st: return "—", "—"
        if "build" in st: return "build-fail", "—"
        return "?", "?"
    peak = statistics.median(r["peak_rss_mib"] for r in runs)
    wall = min(r["wall_s"] for r in runs)
    terms = {r["termination"] for r in runs}
    bad = [t for t in terms if t != "ok"]
    mark = ""
    if bad: mark = " " + "/".join(sorted(bad))
    elif not all(r.get("ok") for r in runs): mark = " !"
    return f"{peak:.1f}{mark}", f"{wall:.2f}{mark}"

def shootout(path, langs, wall):
    recs = load(path)
    rows = []
    for r in recs:
        if r["row"] not in rows: rows.append(r["row"])
    by = {}
    for r in recs: by.setdefault((r["row"], r["lang"]), []).append(r)
    head = "| row | " + " | ".join(langs) + " |"
    print(head); print("|---|" + "---|" * len(langs))
    for row in rows:
        cells = []
        for l in langs:
            p, w = cell(by.get((row, l), [{"stage": "no-port"}]))
            cells.append(w if wall else p)
        print(f"| {row} | " + " | ".join(cells) + " |")

def diag(paths):
    cols = [load(p) for p in paths]
    labels = [c[0]["label"] if c else p for c, p in zip(cols, paths)]
    rows = []
    for c in cols:
        for r in c:
            if r["row"] not in rows: rows.append(r["row"])
    print("| row | " + " | ".join(labels) + " |"); print("|---|" + "---|" * len(labels))
    for row in rows:
        cells = []
        for c in cols:
            p, w = cell([r for r in c if r["row"] == row] or [{"stage": "?"}])
            cells.append(f"{p} MiB / {w} s")
        print(f"| {row} | " + " | ".join(cells) + " |")

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("paths", nargs="+"); ap.add_argument("--langs", default="c,rust,go,java,node,clojure,vs,vs-jit")
    ap.add_argument("--wall", action="store_true"); ap.add_argument("--diag", action="store_true")
    a = ap.parse_args()
    if a.diag: diag(a.paths)
    else: shootout(a.paths[0], a.langs.split(","), a.wall)

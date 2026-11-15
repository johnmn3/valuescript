#!/usr/bin/env python3
"""run_slices.py — the resumable billion-row orchestrator (perf-1brc-revive, 2026-10-24; the shape of the Oct 18
work's run_slices.py, which lived outside the tree).

The stock program holds one input string in the slab (2 GiB cap), so a billion rows (~13.7 GB) run as SLICES: the
input is a set of segment files (generate.js, one per 50M rows); each slice is one process over one slice FILE —
`bench_dump.vs` (the same chunk/worker machinery, dump output `name|min|sum|max|count` in integer tenths) — and the
orchestrator merges the dumps exactly (integer tenths) and formats the bench's output. Every slice's dump is a
checkpoint on disk; a re-run skips the slices whose dump exists and is complete (its row count = the slice's lines),
so a run that dies resumes from banked state.

  run_slices.py --inputs DIR --work DIR --dump P.threads.wasm [--host wasmtime|node] [--workers N]
                [--slice-rows 50000000] [--jobs 1]
  run_slices.py --merge WORK --out OUT.txt       just the merge over the dumps present

A segment of at most --slice-rows lines is a slice in place; a larger one is split into slice files (byte ranges at
newlines, written once under WORK/slices/). Progress: WORK/manifest.json after every slice;
WORK/progress.txt one line per slice (status, wall, rows). Python 3 standard library only.
"""
import argparse
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
VS_DIR = os.path.abspath(os.path.join(HERE, "..", ".."))
VS_MESH = os.path.join(VS_DIR, "term", "hosts", "wasmtime", "vs-mesh")
MESH_MJS = os.path.join(VS_DIR, "wasm-threads", "mesh.mjs")


def host_cmd(host, threads, n, args):
    if host == "wasmtime":
        return [sys.executable, VS_MESH, threads, "--workers", str(n), "--"] + list(args)
    return ["node", MESH_MJS, threads, "--workers", str(n), "--"] + list(args)


def count_lines(path):
    n = 0
    with open(path, "rb") as f:
        while True:
            b = f.read(1 << 24)
            if not b:
                break
            n += b.count(b"\n")
    return n


def split_segments(inputs, work, slice_rows):
    """-> [(slice_path, rows)] in order; slices are written under work/slices once"""
    sdir = os.path.join(work, "slices")
    os.makedirs(sdir, exist_ok=True)
    plan_path = os.path.join(work, "slices.json")
    if os.path.exists(plan_path):
        return json.load(open(plan_path))
    plan = []
    segs = sorted(os.path.join(inputs, f) for f in os.listdir(inputs) if f.endswith(".txt"))
    k = 0
    for seg in segs:
        rows = count_lines(seg)
        if rows <= slice_rows:          # a segment that is one slice is used in place: no copy
            plan.append([seg, rows])
            k += 1
            continue
        with open(seg, "rb") as f:
            rows_in_slice = 0
            out = None
            out_path = None
            while True:
                line = f.readline()
                if not line:
                    break
                if out is None:
                    out_path = os.path.join(sdir, f"slice-{k:05d}.txt")
                    out = open(out_path, "wb")
                    rows_in_slice = 0
                out.write(line)
                rows_in_slice += 1
                if rows_in_slice >= slice_rows:
                    out.close()
                    plan.append([out_path, rows_in_slice])
                    k += 1
                    out = None
            if out is not None:
                out.close()
                plan.append([out_path, rows_in_slice])
                k += 1
    json.dump(plan, open(plan_path, "w"))
    return plan


def dump_complete(dump_path, rows):
    """a dump is complete when it parses and its counts sum to the slice's rows"""
    try:
        total = 0
        with open(dump_path) as f:
            for ln in f:
                p = ln.rstrip("\n").split("|")
                if len(p) != 5:
                    return False
                total += int(p[4])
        return total == rows
    except (OSError, ValueError):
        return False


def fmt_tenths(v):
    neg = v < 0
    a = -v if neg else v
    return ("-" if neg else "") + f"{a // 10}.{a % 10}"


def round_div(a, b):
    neg = a < 0
    aa = -a if neg else a
    q = (aa + b // 2) // b
    return -q if neg else q


def merge(work, out_path):
    m = {}
    ddir = os.path.join(work, "dumps")
    files = sorted(f for f in os.listdir(ddir) if f.endswith(".dump"))
    for fn in files:
        with open(os.path.join(ddir, fn)) as f:
            for ln in f:
                name, mn, sm, mx, cnt = ln.rstrip("\n").split("|")
                mn, sm, mx, cnt = int(mn), int(sm), int(mx), int(cnt)
                s = m.get(name)
                if s is None:
                    m[name] = [mn, sm, mx, cnt]
                else:
                    if mn < s[0]:
                        s[0] = mn
                    s[1] += sm
                    if mx > s[2]:
                        s[2] = mx
                    s[3] += cnt
    entries = sorted(f"{n}={fmt_tenths(s[0])}/{fmt_tenths(round_div(s[1], s[3]))}/{fmt_tenths(s[2])}" for n, s in m.items())
    total = sum(s[3] for s in m.values())
    with open(out_path, "w") as f:
        f.write("{" + ", ".join(entries) + "}\n" + f"stations={len(m)}\n")
    return len(files), len(m), total


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--inputs")
    ap.add_argument("--work", required=True)
    ap.add_argument("--dump")
    ap.add_argument("--host", default="wasmtime")
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--slice-rows", type=int, default=50_000_000)
    ap.add_argument("--jobs", type=int, default=1, help="slices run at once (each uses --workers threads)")
    ap.add_argument("--merge", action="store_true")
    ap.add_argument("--out", default=None)
    ap.add_argument("--timeout", type=int, default=3600)
    a = ap.parse_args()
    work = os.path.abspath(a.work)
    os.makedirs(os.path.join(work, "dumps"), exist_ok=True)
    if a.merge:
        n, st, total = merge(work, a.out or os.path.join(work, "output.txt"))
        print(f"merged {n} dumps: stations={st} total_rows={total}")
        return
    plan = split_segments(os.path.abspath(a.inputs), work, a.slice_rows)
    total_rows = sum(r for _, r in plan)
    manifest_path = os.path.join(work, "manifest.json")
    manifest = json.load(open(manifest_path)) if os.path.exists(manifest_path) else {"slices": {}, "host": a.host, "workers": a.workers}
    print(f"plan: {len(plan)} slices, {total_rows:,} rows; host {a.host}, {a.workers} workers, {a.jobs} job(s)", flush=True)
    t_all = time.time()
    pending = []
    for i, (path, rows) in enumerate(plan):
        dump = os.path.join(work, "dumps", f"slice-{i:05d}.dump")
        if dump_complete(dump, rows):
            manifest["slices"].setdefault(str(i), {"status": "done (resumed)"})
            continue
        pending.append((i, path, rows, dump))
    print(f"{len(plan) - len(pending)} slices already complete, {len(pending)} to run", flush=True)
    running = []
    prog = open(os.path.join(work, "progress.txt"), "a")

    def reap(block):
        nonlocal running
        still = []
        for (i, path, rows, dump, p, t0, err) in running:
            rc = p.wait() if block else p.poll()
            if rc is None:
                still.append((i, path, rows, dump, p, t0, err))
                continue
            wall = time.time() - t0
            ok = rc == 0 and dump_complete(dump, rows)
            manifest["slices"][str(i)] = {"status": "done" if ok else f"FAILED rc={rc}", "wall": round(wall, 2), "rows": rows}
            json.dump(manifest, open(manifest_path, "w"))
            line = f"slice {i:05d} {'done' if ok else 'FAILED rc=%s' % rc} wall={wall:.2f}s rows={rows}"
            prog.write(line + "\n"); prog.flush()
            print(line, flush=True)
            if not ok:
                try:
                    os.rename(dump, dump + ".failed")
                except OSError:
                    pass
        running = still

    for (i, path, rows, dump) in pending:
        while len(running) >= a.jobs:
            reap(False)
            if len(running) >= a.jobs:
                time.sleep(0.2)
        err = open(dump + ".err", "w")
        p = subprocess.Popen(host_cmd(a.host, os.path.abspath(a.dump), a.workers, [path, str(a.workers)]),
                             stdout=open(dump, "w"), stderr=err)
        running.append((i, path, rows, dump, p, time.time(), err))
    while running:
        reap(True)
    n, st, total = merge(work, a.out or os.path.join(work, "output.txt"))
    done = sum(1 for v in manifest["slices"].values() if v["status"].startswith("done"))
    print(f"orchestrator wall {time.time() - t_all:.1f}s; {done}/{len(plan)} slices done; merged {n} dumps: "
          f"stations={st} total_rows={total:,} (expected {total_rows:,})", flush=True)
    manifest["summary"] = {"wall": round(time.time() - t_all, 1), "done": done, "slices": len(plan), "stations": st, "rows": total}
    json.dump(manifest, open(manifest_path, "w"))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""matrix.py — the 1BRC scaling matrix runner (perf-1brc-revive, 2026-10-24).

The Oct 18 methodology, unchanged:
  * two hosts: wasmtime (serial = plain `wasmtime run` of the untransformed module; mesh = vs-mesh) and node
    (serial = `mesh.mjs --serial`; mesh = mesh.mjs);
  * an UNTIMED warm-up run per artifact per host before any timed rep (a first-ever wasmtime run of a module pays
    the module-cache compile; it never enters a cell);
  * worker counts 1/2/3/4/6/8 (any list), median of 3 reps, every run's stdout sha256-hashed and compared to the
    serial run's; every run's stderr kept (a RUN-TRIP is a finding, never smoothed over);
  * per cell: wall, wall ratio (vs the serial median), the CPU critical path (main's CPU + the slowest worker's,
    from the VS_MESH_STATS line) / the serial CPU denominator (the smaller of the serial process CPU and the
    1-worker thread-sum), worker CPU [min, max], thread-sum, clock_bumps; the 1-minute load before and after.

Usage:
  matrix.py --wasm P.wasm --threads P.threads.wasm --input FILE --out DIR [--hosts wasmtime,node]
            [--workers 1,2,3,4,6,8] [--reps 3] [--label L] [--ref REF.txt] [--timeout 900]
  matrix.py --resummarize DIR          rebuild DIR/summary.{json,md} from DIR/runs.jsonl + the kept .err files
Writes DIR/runs.jsonl (every run), DIR/summary.json, DIR/summary.md, DIR/<tag>.{out,err}.
Python 3 standard library only.
"""
import argparse
import hashlib
import json
import os
import re
import resource
import statistics
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
VS_DIR = os.path.abspath(os.path.join(HERE, "..", ".."))
VS_MESH = os.path.join(VS_DIR, "term", "hosts", "wasmtime", "vs-mesh")
MESH_MJS = os.path.join(VS_DIR, "wasm-threads", "mesh.mjs")
WFLAGS = ["-W", "exceptions=y", "-W", "shared-memory=y"]


def load1():
    try:
        return os.getloadavg()[0]
    except OSError:
        return -1.0


def sha(s):
    return hashlib.sha256(s.encode() if isinstance(s, str) else s).hexdigest()


def run(cmd, timeout, env_extra=None):
    env = dict(os.environ)
    if env_extra:
        env.update(env_extra)
    r0 = resource.getrusage(resource.RUSAGE_CHILDREN)
    t0 = time.time()
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, env=env)
        rc, so, se = p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired as e:
        rc = None
        so = e.stdout.decode() if isinstance(e.stdout, bytes) else (e.stdout or "")
        se = e.stderr.decode() if isinstance(e.stderr, bytes) else (e.stderr or "")
    wall = time.time() - t0
    r1 = resource.getrusage(resource.RUSAGE_CHILDREN)
    cpu = (r1.ru_utime - r0.ru_utime) + (r1.ru_stime - r0.ru_stime)
    return rc, so, se, wall, cpu


def mesh_stats(se):
    """the VS_MESH_STATS line both hosts print at exit (vs-mesh prefixes it `vs-mesh: `)"""
    m = re.search(r"stats host=\S+.*", se)
    if not m:
        return None
    line = m.group(0)
    st = {"line": line}
    mm = re.search(r"wall_ms=(\d+)", line)
    st["wall_ms"] = int(mm.group(1)) if mm else None
    mm = re.search(r"clock_bumps=(\d+)", line)
    st["clock_bumps"] = int(mm.group(1)) if mm else None
    st["cpu"] = {int(a): int(b) / 1000.0 for a, b in re.findall(r"cpu_ms\[(\d+)\]=(\d+)", line)}
    mm = re.search(r"alloc_events=(\d+)", se)
    st["alloc_events"] = int(mm.group(1)) if mm else None
    return st


def serial_cmd(host, wasm, args):
    if host == "wasmtime":
        return ["wasmtime", "run"] + WFLAGS + ["--dir", "/", wasm] + list(args)
    return ["node", MESH_MJS, wasm, "--serial", "--"] + list(args)


def mesh_cmd(host, threads, n, args):
    if host == "wasmtime":
        return [sys.executable, VS_MESH, threads, "--workers", str(n), "--"] + list(args)
    return ["node", MESH_MJS, threads, "--workers", str(n), "--"] + list(args)


def summarize(out, meta, runs):
    """meta: the matrix's identity; runs: every run record (with 'stats' parsed and 'trip'); -> summary dict + md"""
    summary = dict(meta)
    summary["hosts"] = {}
    ref_sha = meta.get("ref_sha256")
    for host in meta["host_order"]:
        H = {"serial": {}, "cells": {}}
        ser = [r for r in runs if r["host"] == host and r["kind"] == "serial"]
        ok = [r for r in ser if r["rc"] == 0]
        anchor = ok[0]["out_sha"] if ok else None
        H["serial"] = {"wall": statistics.median([r["wall"] for r in ok]) if ok else None,
                       "cpu_proc": statistics.median([r["cpu"] for r in ok]) if ok else None,
                       "walls": [r["wall"] for r in ser], "cpus": [r["cpu"] for r in ser],
                       "shas": [r["out_sha"] for r in ser], "rcs": [r["rc"] for r in ser],
                       "sha": anchor, "matches_ref": (anchor == ref_sha) if ref_sha else None}
        w1_threadsum = []
        for n in meta["workers"]:
            cell = [r for r in runs if r["host"] == host and r["kind"] == "mesh" and r["n"] == n]
            good = [r for r in cell if r["rc"] == 0 and r["out_sha"] == anchor and r["stats"]]
            C = {"runs": len(cell), "good": len(good), "rcs": [r["rc"] for r in cell],
                 "shas": [r["out_sha"][:16] for r in cell], "trips": [r["trip"] for r in cell if r.get("trip")],
                 "walls": [r["wall"] for r in cell]}
            if good:
                walls = [r["wall"] for r in good]
                mains = [r["stats"]["cpu"].get(0, 0.0) for r in good]
                wmax = [max([v for k, v in r["stats"]["cpu"].items() if k > 0] or [0.0]) for r in good]
                wmin = [min([v for k, v in r["stats"]["cpu"].items() if k > 0] or [0.0]) for r in good]
                tsum = [sum(r["stats"]["cpu"].values()) for r in good]
                C.update({"wall": statistics.median(walls), "main_cpu": statistics.median(mains),
                          "worker_cpu_max": statistics.median(wmax), "worker_cpu_min": statistics.median(wmin),
                          "thread_sum": statistics.median(tsum),
                          "cpu_path": statistics.median([m + w for m, w in zip(mains, wmax)]),
                          "clock_bumps": [r["stats"]["clock_bumps"] for r in good],
                          "alloc_events": [r["stats"].get("alloc_events") for r in good],
                          "proc_cpu": statistics.median([r["cpu"] for r in good])})
                if n == 1:
                    w1_threadsum = tsum
            H["cells"][str(n)] = C
        s_wall = H["serial"]["wall"]
        s_cpu = H["serial"]["cpu_proc"]
        if w1_threadsum and s_cpu is not None:
            s_cpu = min(s_cpu, statistics.median(w1_threadsum))
        H["serial"]["cpu_denom"] = s_cpu
        for n, C in H["cells"].items():
            if "wall" in C and s_wall:
                C["wall_ratio"] = C["wall"] / s_wall
                C["cpu_path_ratio"] = C["cpu_path"] / s_cpu if s_cpu else None
        summary["hosts"][host] = H
    with open(os.path.join(out, "summary.json"), "w") as f:
        json.dump(summary, f, indent=1)
    lines = [f"### matrix {meta.get('label', '')} — input sha {meta['input_sha256'][:16]}…, ref sha "
             f"{(ref_sha or 'n/a')[:16]}…, load start {meta.get('load_start', -1):.2f} end {meta.get('load_end', -1):.2f}",
             ""]
    for host, H in summary["hosts"].items():
        S = H["serial"]
        if S["wall"] is None:
            lines.append(f"**{host}** serial FAILED rcs {S['rcs']}")
            continue
        lines.append(f"**{host}** serial wall {S['wall']:.2f} s (reps {', '.join(f'{w:.2f}' for w in S['walls'])}), "
                     f"process CPU {S['cpu_proc']:.2f} s, CPU denominator {S['cpu_denom']:.2f} s, serial sha "
                     f"{(S['sha'] or 'FAIL')[:16]}… matches ref: {S['matches_ref']}")
        lines.append("")
        lines.append("| host | workers | good/runs | wall s | wall ratio | cpu-path ratio | main CPU | worker CPU [min,max] | thread-sum | clock_bumps |")
        lines.append("|---|---|---|---|---|---|---|---|---|---|")
        for n, C in H["cells"].items():
            if "wall" in C:
                note = "" if C["good"] == C["runs"] else f" ({C['runs'] - C['good']} bad: rcs {C['rcs']})"
                lines.append(f"| {host} | {n} | {C['good']}/{C['runs']}{note} | {C['wall']:.2f} | {C['wall_ratio']:.3f} | "
                             f"{C['cpu_path_ratio']:.3f} | {C['main_cpu']:.2f} | [{C['worker_cpu_min']:.2f}, "
                             f"{C['worker_cpu_max']:.2f}] | {C['thread_sum']:.1f} | {C['clock_bumps'][0]:,} |")
            else:
                lines.append(f"| {host} | {n} | {C['good']}/{C['runs']} | FAIL | | | | | | rcs {C['rcs']} trips {C['trips']} |")
        lines.append("")
    md = "\n".join(lines) + "\n"
    with open(os.path.join(out, "summary.md"), "w") as f:
        f.write(md)
    print(md)
    return summary


def resummarize(out):
    meta = json.load(open(os.path.join(out, "summary.json")))
    meta = {k: v for k, v in meta.items() if k != "hosts"}
    runs = []
    for ln in open(os.path.join(out, "runs.jsonl")):
        r = json.loads(ln)
        if r["kind"] not in ("serial", "mesh"):
            continue
        try:
            se = open(os.path.join(out, r["tag"] + ".err")).read()
        except OSError:
            se = ""
        r["stats"] = mesh_stats(se)
        m = re.search(r"RUN-TRIP.*", se)
        r["trip"] = m.group(0)[:300] if m else None
        runs.append(r)
    meta.setdefault("host_order", sorted({r["host"] for r in runs}, key=["wasmtime", "node"].index))
    meta.setdefault("workers", sorted({r["n"] for r in runs if r["kind"] == "mesh"}))
    summarize(out, meta, runs)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--resummarize", default=None)
    ap.add_argument("--wasm")
    ap.add_argument("--threads")
    ap.add_argument("--input")
    ap.add_argument("--out")
    ap.add_argument("--hosts", default="wasmtime,node")
    ap.add_argument("--workers", default="1,2,3,4,6,8")
    ap.add_argument("--reps", type=int, default=3)
    ap.add_argument("--label", default="")
    ap.add_argument("--ref", default=None, help="expected stdout file (the correctness anchor)")
    ap.add_argument("--timeout", type=int, default=900)
    ap.add_argument("--no-warmup", action="store_true")
    a = ap.parse_args()
    if a.resummarize:
        resummarize(os.path.abspath(a.resummarize))
        return
    if not (a.wasm and a.threads and a.input and a.out):
        ap.error("--wasm, --threads, --input and --out are required (or --resummarize DIR)")

    out = os.path.abspath(a.out)
    os.makedirs(out, exist_ok=True)
    wasm, threads, inp = map(os.path.abspath, (a.wasm, a.threads, a.input))
    hosts = [h for h in a.hosts.split(",") if h]
    workers = [int(w) for w in a.workers.split(",") if w]
    ref_sha = sha(open(a.ref, "rb").read()) if a.ref else None
    runs_f = open(os.path.join(out, "runs.jsonl"), "a")
    meta = {"label": a.label, "input": inp, "input_sha256": sha(open(inp, "rb").read()), "wasm": wasm,
            "threads": threads, "wasm_sha256": sha(open(wasm, "rb").read()),
            "threads_sha256": sha(open(threads, "rb").read()), "ref_sha256": ref_sha,
            "started": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "load_start": load1(), "host_order": hosts,
            "workers": workers, "reps": a.reps}
    runs = []

    def record(rec, tag):
        rec["tag"] = tag
        so, se = rec.pop("stdout"), rec.pop("stderr")
        runs_f.write(json.dumps(rec) + "\n")
        runs_f.flush()
        with open(os.path.join(out, tag + ".out"), "w") as f:
            f.write(so)
        with open(os.path.join(out, tag + ".err"), "w") as f:
            f.write(se)
        print(f"{tag}: rc={rec['rc']} wall={rec['wall']:.2f}s cpu={rec.get('cpu', 0):.2f}s sha={rec['out_sha'][:12]}"
              + (f" stats={rec['stats']['line'][:160]}" if rec.get("stats") else ""), flush=True)
        if rec["kind"] in ("serial", "mesh"):
            runs.append(rec)

    for host in hosts:
        meta[f"load_before_{host}"] = load1()
        if not a.no_warmup:
            for kind, cmd in (("serial", serial_cmd(host, wasm, [inp, "1"])),
                              ("mesh", mesh_cmd(host, threads, 1, [inp, "1"]))):
                rc, so, se, wall, cpu = run(cmd, a.timeout, {"VS_MESH_STATS": "1"})
                record({"host": host, "kind": "warmup-" + kind, "n": 1, "rep": 0, "rc": rc, "wall": wall, "cpu": cpu,
                        "out_sha": sha(so), "stdout": so, "stderr": se, "stats": mesh_stats(se)},
                       f"warmup-{host}-{kind}")
        for rep in range(1, a.reps + 1):
            rc, so, se, wall, cpu = run(serial_cmd(host, wasm, [inp, "1"]), a.timeout, {"VS_MESH_STATS": "1"})
            record({"host": host, "kind": "serial", "n": 1, "rep": rep, "rc": rc, "wall": wall, "cpu": cpu,
                    "out_sha": sha(so), "stdout": so, "stderr": se, "stats": mesh_stats(se), "load": load1(),
                    "trip": (re.search(r"RUN-TRIP.*", se).group(0)[:300] if re.search(r"RUN-TRIP", se) else None)},
                   f"serial-{host}-{rep}")
        for n in workers:
            for rep in range(1, a.reps + 1):
                rc, so, se, wall, cpu = run(mesh_cmd(host, threads, n, [inp, str(n)]), a.timeout,
                                            {"VS_MESH_STATS": "1"})
                record({"host": host, "kind": "mesh", "n": n, "rep": rep, "rc": rc, "wall": wall, "cpu": cpu,
                        "out_sha": sha(so), "stdout": so, "stderr": se, "stats": mesh_stats(se), "load": load1(),
                        "trip": (re.search(r"RUN-TRIP.*", se).group(0)[:300] if re.search(r"RUN-TRIP", se) else None)},
                       f"mesh-{host}-{n}w-{rep}")
        meta[f"load_after_{host}"] = load1()
        summarize(out, meta, runs)
    meta["finished"] = time.strftime("%Y-%m-%dT%H:%M:%S%z")
    meta["load_end"] = load1()
    summarize(out, meta, runs)


if __name__ == "__main__":
    main()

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

THE SPIKE (1BRC Unit 1 leave-one-out, operator 2026-11-05: "spike out that plan" -> "measure each piece"):
  * --u1-off MASKS runs every cell once per mask, the masks interleaved inside each rep (so load drift lands on every
    mask alike). MASKS is `;`-separated; each mask is `on` (every Unit 1 item ON: no VS_U1_OFF), `all` (all five OFF),
    or a `,`-list of the kernel's item names, lazy · flushgate · handover · logstage · derive (boot.vs u1_bit, the
    U1_OFF bits 1 2 4 8 16, header-map.vs row 972). `loo` = on;lazy;flushgate;handover;logstage;derive;all. A name
    outside the five is refused here, before any run (boot ignores an unknown token, so a misspelling would otherwise
    run all-ON under an OFF label).
  * --base-wasm/--base-threads add a row `pre-u1`: another pair (the landed a95564255f pair, the true pre-Unit-1
    kernel — 22f1b1c132^ = 64504892a0 already carries Area 4 O1 and the always-counted FLUSH_CALLS/EMPTY adds, and
    O3-C1 has no switch) run with no VS_U1_OFF, interleaved with the masks, its stdout held to the same anchor.
  * every run gets a MINIMAL environment (PATH, HOME and a few loader/cache variables, the caller's VS_* variables,
    the cell's VS_U1_OFF and VS_MESH_STATS=1), never the caller's whole environment: boot.vs enc-policy! reads the
    environ only when it fits its staging block (<= 4080 B, <= 508 entries; boot.vs:13769), and both mesh hosts hand
    the guest their whole process environment (vs-mesh WasiConfig.inherit_env, mesh.mjs `env: process.env`) — this
    box's measured 9,249 B — so the switch would be silently skipped. The guest-visible environment is sized here and
    a cell over the cap is refused before it runs. The serial wasmtime row gets the same VS_* variables as `--env`.
  * the mask is checked where the host can read it: vs-mesh prints `u1off=<cell 972>` on its stats line, and a
    wasmtime mesh run whose read mask differs from the requested one stops the matrix (exit 3). The serial wasmtime
    and node rows have no readout (plain `wasmtime run` prints no stats; mesh.mjs is JavaScript and is not edited):
    their mask holds by construction — the same environment bytes, sized under the cap, the same kernel parse the
    vs-mesh rows of that mask confirm — and the summary says which masks were confirmed.
  * every run's own maxrss (os.wait4 of that child) is recorded, so each item's memory effect is a column.

Usage:
  matrix.py --wasm P.wasm --threads P.threads.wasm --input FILE --out DIR [--hosts wasmtime,node]
            [--workers 1,2,3,4,6,8] [--reps 3] [--label L] [--ref REF.txt] [--timeout 900]
            [--u1-off MASKS] [--base-wasm PRE.wasm --base-threads PRE.threads.wasm]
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
import tempfile
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
VS_DIR = os.path.abspath(os.path.join(HERE, "..", ".."))
VS_MESH = os.path.join(VS_DIR, "term", "hosts", "wasmtime", "vs-mesh")
MESH_MJS = os.path.join(VS_DIR, "wasm-threads", "mesh.mjs")
WFLAGS = ["-W", "exceptions=y", "-W", "shared-memory=y"]

# THE SPIKE's items, as boot.vs u1_bit spells them (the U1_OFF bits, header-map.vs row 972)
U1_ITEMS = {"lazy": 1, "flushgate": 2, "handover": 4, "logstage": 8, "derive": 16}
U1_LOO = "on;lazy;flushgate;handover;logstage;derive;all"
# boot.vs enc-policy!'s staging limits (boot.vs:13769: cnt * 4 <= 2032, sz <= 4080): over either, no switch is read
ENV_CAP_BYTES = 4080
ENV_CAP_COUNT = 508
# what a host process needs to start, kept when the caller has it (every VS_* variable is kept too)
ENV_KEEP = ("PATH", "HOME", "PYTHONPATH", "PYTHONHOME", "LD_LIBRARY_PATH", "TMPDIR", "XDG_CACHE_HOME",
            "XDG_CONFIG_HOME", "WASMTIME_CACHE_DIR", "NODE_PATH")
DOORBELL_ENTRY = "VS_EVE_DOORBELL=2147418112"   # vs-mesh adds it under VS_MESH_MMAP=1 (vs-mesh: os.environ, 0x7FFF0000)


def load1():
    try:
        return os.getloadavg()[0]
    except OSError:
        return -1.0


def sha(s):
    return hashlib.sha256(s.encode("utf-8", "surrogateescape") if isinstance(s, str) else s).hexdigest()


def die(code, msg):
    sys.stderr.write(f"matrix.py: {msg}\n")
    sys.exit(code)


def parse_masks(spec):
    """--u1-off MASKS -> [(label, VS_U1_OFF value or None, bits)]; a name outside U1_ITEMS is refused"""
    if spec == "loo":
        spec = U1_LOO
    out = []
    for m in spec.split(";"):
        m = m.strip()
        if m == "on":
            out.append(("on", None, 0))
            continue
        names = list(U1_ITEMS) if m == "all" else m.split(",")
        bad = [n for n in names if n not in U1_ITEMS]
        if bad or not m:
            die(2, f"--u1-off: {bad or [m]} is not on|all or one of {', '.join(U1_ITEMS)} (boot.vs u1_bit ignores an "
                   f"unknown token, so it would run all-ON under an OFF label)")
        bits = 0
        for n in names:
            bits |= U1_ITEMS[n]
        out.append(("all" if m == "all" else m, ",".join(names), bits))
    labels = [l for l, _, _ in out]
    if len(set(labels)) != len(labels):
        die(2, f"--u1-off: a mask is named twice: {labels}")
    return out


def base_env():
    """the caller's environment cut to what a host needs plus its VS_* variables (never its VS_U1_OFF: --u1-off)"""
    if "VS_U1_OFF" in os.environ:
        die(2, "VS_U1_OFF is set in the caller's environment; name the masks with --u1-off instead, so each cell's "
               "mask is the one recorded")
    return {k: v for k, v in os.environ.items() if k in ENV_KEEP or k.startswith("VS_")}


def guest_vs_env(env):
    """the VS_* variables a serial `wasmtime run` passes as --env (host-only VS_MESH_* knobs excluded)"""
    return {k: v for k, v in env.items() if k.startswith("VS_") and not k.startswith("VS_MESH_")}


def check_guest_env(entries, what):
    """refuse a run whose guest environ boot would skip (boot.vs:13769)"""
    size = sum(len(e.encode("utf-8", "surrogateescape")) + 1 for e in entries)
    if size > ENV_CAP_BYTES or len(entries) > ENV_CAP_COUNT:
        die(2, f"{what}: the guest environment is {size} B in {len(entries)} entries, over boot's staging cap "
               f"({ENV_CAP_BYTES} B, {ENV_CAP_COUNT} entries; boot.vs:13769): boot would read no VS_* switch. "
               f"Trim the caller's VS_* / PATH")
    return size


def guest_entries(host, kind, env):
    """the environ strings the guest of this command sees"""
    if host == "wasmtime" and kind == "serial":
        return [f"{k}={v}" for k, v in guest_vs_env(env).items()]
    ents = [f"{k}={v}" for k, v in env.items()]
    if host == "wasmtime" and env.get("VS_MESH_MMAP") == "1":
        ents.append(DOORBELL_ENTRY)
    return ents


def run(cmd, timeout, env):
    """one child, its own rusage (os.wait4): rc (None on timeout), stdout, stderr, wall, CPU, maxrss KiB"""
    killed = []

    t0 = time.time()
    with tempfile.TemporaryFile() as fo, tempfile.TemporaryFile() as fe:
        p = subprocess.Popen(cmd, stdout=fo, stderr=fe, env=env)

        def kill():
            killed.append(1)
            p.kill()

        timer = threading.Timer(timeout, kill)
        timer.start()
        try:
            _, status, ru = os.wait4(p.pid, 0)
        finally:
            timer.cancel()
        wall = time.time() - t0
        p.returncode = os.waitstatus_to_exitcode(status)
        rc = None if killed else p.returncode
        fo.seek(0)
        fe.seek(0)
        so = fo.read().decode("utf-8", "surrogateescape")
        se = fe.read().decode("utf-8", "surrogateescape")
    return rc, so, se, wall, ru.ru_utime + ru.ru_stime, ru.ru_maxrss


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
    mm = re.search(r"u1off=(\d+)", line)          # vs-mesh: header cell 972 at exit (THE SPIKE's mask)
    st["u1off"] = int(mm.group(1)) if mm else None
    return st


def serial_cmd(host, wasm, args, env=None):
    if host == "wasmtime":
        envs = []
        for k, v in guest_vs_env(env or {}).items():
            envs += ["--env", f"{k}={v}"]
        return ["wasmtime", "run"] + WFLAGS + envs + ["--dir", "/", wasm] + list(args)
    return ["node", MESH_MJS, wasm, "--serial", "--"] + list(args)


def mesh_cmd(host, threads, n, args):
    if host == "wasmtime":
        return [sys.executable, VS_MESH, threads, "--workers", str(n), "--"] + list(args)
    return ["node", MESH_MJS, threads, "--workers", str(n), "--"] + list(args)


def med(xs):
    xs = [x for x in xs if x is not None]
    return statistics.median(xs) if xs else None


def block(host, ser, cells_by_n, anchor, workers):
    """one host x one mask: the serial row and the per-worker cells (the Oct 18 columns + maxrss, + the mask read)"""
    ok = [r for r in ser if r["rc"] == 0 and r["out_sha"] == anchor]
    S = {"wall": med([r["wall"] for r in ok]), "cpu_proc": med([r["cpu"] for r in ok]),
         "maxrss_kb": med([r.get("maxrss_kb") for r in ok]),
         "walls": [r["wall"] for r in ser], "cpus": [r["cpu"] for r in ser],
         "shas": [r["out_sha"] for r in ser], "rcs": [r["rc"] for r in ser],
         "good": len(ok), "runs": len(ser), "sha_ok": all(r["out_sha"] == anchor for r in ser if r["rc"] == 0)}
    H = {"serial": S, "cells": {}}
    w1_threadsum = []
    for n in workers:
        cell = cells_by_n.get(n, [])
        good = [r for r in cell if r["rc"] == 0 and r["out_sha"] == anchor and r["stats"]]
        C = {"runs": len(cell), "good": len(good), "rcs": [r["rc"] for r in cell],
             "shas": [r["out_sha"][:16] for r in cell], "trips": [r["trip"] for r in cell if r.get("trip")],
             "walls": [r["wall"] for r in cell],
             "u1off_read": sorted({r["stats"].get("u1off") for r in cell if r.get("stats")} - {None})}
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
                      "proc_cpu": statistics.median([r["cpu"] for r in good]),
                      "maxrss_kb": med([r.get("maxrss_kb") for r in good])})
            if n == 1:
                w1_threadsum = tsum
        H["cells"][str(n)] = C
    s_cpu = S["cpu_proc"]
    if w1_threadsum and s_cpu is not None:
        s_cpu = min(s_cpu, statistics.median(w1_threadsum))
    S["cpu_denom"] = s_cpu
    for n, C in H["cells"].items():
        if "wall" in C and S["wall"]:
            C["wall_ratio"] = C["wall"] / S["wall"]
            C["cpu_path_ratio"] = C["cpu_path"] / s_cpu if s_cpu else None
    return H


def summarize(out, meta, runs):
    """meta: the matrix's identity; runs: every run record (with 'stats' parsed and 'trip'); -> summary dict + md.
    One block per host per mask; every mask's stdout is held to ONE anchor per host (stdout byte-identical in every
    mode), the first good serial run of the first mask; then THE SPIKE's leave-one-out deltas against mask `on`."""
    summary = dict(meta)
    summary["hosts"] = {}
    ref_sha = meta.get("ref_sha256")
    masks = meta.get("mask_order") or ["-"]
    for host in meta["host_order"]:
        hr = [r for r in runs if r["host"] == host]
        anchor = None
        for m in masks:
            ok = [r for r in hr if r["kind"] == "serial" and r.get("mask", "-") == m and r["rc"] == 0]
            if ok:
                anchor = ok[0]["out_sha"]
                break
        HM = {"anchor": anchor, "matches_ref": (anchor == ref_sha) if (ref_sha and anchor) else None, "masks": {}}
        for m in masks:
            mr = [r for r in hr if r.get("mask", "-") == m]
            ser = [r for r in mr if r["kind"] == "serial"]
            cells = {n: [r for r in mr if r["kind"] == "mesh" and r["n"] == n] for n in meta["workers"]}
            B = block(host, ser, cells, anchor, meta["workers"])
            want = (meta.get("mask_bits") or {}).get(m)
            reads = sorted({r["stats"].get("u1off") for r in mr if r["kind"] == "mesh" and r.get("stats")} - {None})
            B["u1off_want"] = want
            # True/False where a host reads cell 972 (vs-mesh); "no-readout" on node and the serial rows, whose mask
            # holds by construction and is confirmed by this mask's vs-mesh row
            B["u1off_confirmed"] = None if want is None else ((reads == [want]) if reads else "no-readout")
            HM["masks"][m] = B
        summary["hosts"][host] = HM
    with open(os.path.join(out, "summary.json"), "w") as f:
        json.dump(summary, f, indent=1)

    def mb(kb):
        return f"{kb / 1024:.0f}" if kb is not None else "-"

    lines = [f"### matrix {meta.get('label', '')} — input sha {meta['input_sha256'][:16]}…, ref sha "
             f"{(ref_sha or 'n/a')[:16]}…, load start {meta.get('load_start', -1):.2f} end {meta.get('load_end', -1):.2f}",
             ""]
    for host, HM in summary["hosts"].items():
        lines.append(f"**{host}** anchor sha {(HM['anchor'] or 'FAIL')[:16]}… matches ref: {HM['matches_ref']}")
        lines.append("")
        for m, B in HM["masks"].items():
            S = B["serial"]
            tag = "" if m == "-" else (f" mask `{m}` (U1_OFF want {B['u1off_want']}, cell 972 read back: "
                                       f"{B['u1off_confirmed']})" if B["u1off_want"] is not None else f" row `{m}`")
            if S["wall"] is None:
                lines.append(f"**{host}**{tag} serial FAILED rcs {S['rcs']} (stdout = anchor: {S['sha_ok']})")
                lines.append("")
                continue
            lines.append(f"**{host}**{tag} serial wall {S['wall']:.2f} s (reps {', '.join(f'{w:.2f}' for w in S['walls'])}), "
                         f"process CPU {S['cpu_proc']:.2f} s, CPU denominator {S['cpu_denom']:.2f} s, maxrss "
                         f"{mb(S['maxrss_kb'])} MiB, {S['good']}/{S['runs']} good, stdout = anchor: {S['sha_ok']}")
            lines.append("")
            lines.append("| host | workers | good/runs | wall s | wall ratio | cpu-path ratio | main CPU | worker CPU [min,max] | thread-sum | clock_bumps | maxrss MiB |")
            lines.append("|---|---|---|---|---|---|---|---|---|---|---|")
            for n, C in B["cells"].items():
                if "wall" in C:
                    note = "" if C["good"] == C["runs"] else f" ({C['runs'] - C['good']} bad: rcs {C['rcs']})"
                    lines.append(f"| {host} | {n} | {C['good']}/{C['runs']}{note} | {C['wall']:.2f} | {C['wall_ratio']:.3f} | "
                                 f"{C['cpu_path_ratio']:.3f} | {C['main_cpu']:.2f} | [{C['worker_cpu_min']:.2f}, "
                                 f"{C['worker_cpu_max']:.2f}] | {C['thread_sum']:.1f} | {C['clock_bumps'][0]:,} | "
                                 f"{mb(C['maxrss_kb'])} |")
                else:
                    lines.append(f"| {host} | {n} | {C['good']}/{C['runs']} | FAIL | | | | | | rcs {C['rcs']} trips {C['trips']} | |")
            lines.append("")
        # THE SPIKE: each row against mask `on` (Unit 1 as written): + is slower / bigger with the item OFF, i.e. the
        # item's own saving; `all` is the switched all-OFF row, `pre-u1` the pre-Unit-1 pair (their gap: O1, O3-C1 and
        # the unswitched counters, which no switch covers)
        if "on" in HM["masks"] and len(HM["masks"]) > 1:
            on = HM["masks"]["on"]
            lines.append(f"**{host}** leave-one-out vs `on` (Δ = row − on; wall s, maxrss MiB)")
            lines.append("")
            cols = ["serial"] + [str(n) for n in meta["workers"]]
            lines.append("| row | " + " | ".join(f"{c} Δwall | {c} Δrss" for c in cols) + " |")
            lines.append("|---|" + "---|---|" * len(cols))

            def d(a, b, scale=1.0):
                return f"{(a - b) / scale:+.2f}" if (a is not None and b is not None) else "-"

            for m, B in HM["masks"].items():
                if m == "on":
                    continue
                row = [d(B["serial"]["wall"], on["serial"]["wall"]), d(B["serial"]["maxrss_kb"], on["serial"]["maxrss_kb"], 1024)]
                for n in meta["workers"]:
                    c, o = B["cells"].get(str(n), {}), on["cells"].get(str(n), {})
                    row += [d(c.get("wall"), o.get("wall")), d(c.get("maxrss_kb"), o.get("maxrss_kb"), 1024)]
                lines.append(f"| {m} | " + " | ".join(row) + " |")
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
            se = open(os.path.join(out, r["tag"] + ".err"), encoding="utf-8", errors="surrogateescape").read()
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
    ap.add_argument("--u1-off", default=None, help="THE SPIKE's masks: `loo`, or `;`-separated on|all|<item,...>")
    ap.add_argument("--base-wasm", default=None, help="the pre-Unit-1 pair's serial module (row `pre-u1`)")
    ap.add_argument("--base-threads", default=None, help="the pre-Unit-1 pair's threads module (row `pre-u1`)")
    a = ap.parse_args()
    if a.resummarize:
        resummarize(os.path.abspath(a.resummarize))
        return
    if not (a.wasm and a.threads and a.input and a.out):
        ap.error("--wasm, --threads, --input and --out are required (or --resummarize DIR)")
    if bool(a.base_wasm) != bool(a.base_threads):
        ap.error("--base-wasm and --base-threads go together")

    out = os.path.abspath(a.out)
    os.makedirs(out, exist_ok=True)
    wasm, threads, inp = map(os.path.abspath, (a.wasm, a.threads, a.input))
    hosts = [h for h in a.hosts.split(",") if h]
    workers = [int(w) for w in a.workers.split(",") if w]
    ref_sha = sha(open(a.ref, "rb").read()) if a.ref else None

    # the rows: (label, VS_U1_OFF value or None, bits or None (no check), wasm, threads)
    if a.u1_off:
        rows = [(l, v, b, wasm, threads) for l, v, b in parse_masks(a.u1_off)]
    else:
        rows = [("-", None, None, wasm, threads)]
    if a.base_wasm:
        rows.append(("pre-u1", None, None, os.path.abspath(a.base_wasm), os.path.abspath(a.base_threads)))
    env0 = base_env()

    def cell_env(row):
        env = dict(env0)
        env["VS_MESH_STATS"] = "1"
        if row[1]:
            env["VS_U1_OFF"] = row[1]
        return env

    # every command's guest environment sized against boot's cap BEFORE the first run (a matrix never half-runs)
    for host in hosts:
        for row in rows:
            for kind in ("serial", "mesh"):
                check_guest_env(guest_entries(host, kind, cell_env(row)), f"{host} {kind} row {row[0]}")

    runs_f = open(os.path.join(out, "runs.jsonl"), "a")
    meta = {"label": a.label, "input": inp, "input_sha256": sha(open(inp, "rb").read()), "wasm": wasm,
            "threads": threads, "wasm_sha256": sha(open(wasm, "rb").read()),
            "threads_sha256": sha(open(threads, "rb").read()), "ref_sha256": ref_sha,
            "started": time.strftime("%Y-%m-%dT%H:%M:%S%z"), "load_start": load1(), "host_order": hosts,
            "workers": workers, "reps": a.reps, "mask_order": [r[0] for r in rows],
            "mask_bits": {r[0]: r[2] for r in rows}, "mask_env": {r[0]: r[1] for r in rows},
            "env_keys": sorted(env0)}
    if a.base_wasm:
        meta.update({"base_wasm": rows[-1][3], "base_threads": rows[-1][4],
                     "base_wasm_sha256": sha(open(rows[-1][3], "rb").read()),
                     "base_threads_sha256": sha(open(rows[-1][4], "rb").read())})
    runs = []

    def record(rec, tag, row):
        rec["tag"] = tag
        rec["mask"] = row[0]
        rec["u1off_want"] = row[2]
        so, se = rec.pop("stdout"), rec.pop("stderr")
        st = rec.get("stats")
        rec["u1off_read"] = st.get("u1off") if st else None
        runs_f.write(json.dumps(rec) + "\n")
        runs_f.flush()
        with open(os.path.join(out, tag + ".out"), "w", encoding="utf-8", errors="surrogateescape") as f:
            f.write(so)
        with open(os.path.join(out, tag + ".err"), "w", encoding="utf-8", errors="surrogateescape") as f:
            f.write(se)
        print(f"{tag}: rc={rec['rc']} wall={rec['wall']:.2f}s cpu={rec.get('cpu', 0):.2f}s "
              f"maxrss={rec.get('maxrss_kb', 0) // 1024}MiB sha={rec['out_sha'][:12]}"
              + (f" u1off={rec['u1off_read']}" if rec["u1off_read"] is not None else "")
              + (f" stats={st['line'][:160]}" if st else ""), flush=True)
        if rec["kind"] in ("serial", "mesh"):
            runs.append(rec)
        # THE SPIKE's mask check, where the host reads it (vs-mesh's u1off=, cell 972): a cell that did not run the
        # requested mask stops the matrix — every later cell would be labelled with a mode it did not run
        if row[2] is not None and rec["host"] == "wasmtime" and rec["kind"].endswith("mesh") and rec["rc"] == 0:
            if rec["u1off_read"] != row[2]:
                summarize(out, meta, runs)
                die(3, f"{tag}: requested U1_OFF {row[2]} ({row[1] or 'on'}), vs-mesh read "
                       f"{rec['u1off_read']} at cell 972 — the switch did not take; matrix stopped")

    def one(host, kind, row, n, rep, tag):
        env = cell_env(row)
        args = [inp, str(n) if kind == "mesh" else "1"]
        cmd = (serial_cmd(host, row[3], args, env) if kind.endswith("serial")
               else mesh_cmd(host, row[4], n, args))
        rc, so, se, wall, cpu, rss = run(cmd, a.timeout, env)
        trip = re.search(r"RUN-TRIP.*", se)
        record({"host": host, "kind": kind, "n": n, "rep": rep, "rc": rc, "wall": wall, "cpu": cpu,
                "maxrss_kb": rss, "out_sha": sha(so), "stdout": so, "stderr": se, "stats": mesh_stats(se),
                "load": load1(), "trip": trip.group(0)[:300] if trip else None}, tag, row)

    def slug(row):
        return "" if row[0] == "-" else "-" + re.sub(r"[^a-z0-9]+", "_", row[0])

    for host in hosts:
        meta[f"load_before_{host}"] = load1()
        if not a.no_warmup:
            # one untimed warm-up per artifact per host (the module-cache compile), the first row of each pair
            seen = set()
            for row in rows:
                if (row[3], row[4]) in seen:
                    continue
                seen.add((row[3], row[4]))
                for kind in ("serial", "mesh"):
                    one(host, "warmup-" + kind, row, 1, 0, f"warmup-{host}-{kind}{slug(row)}")
        # the masks interleaved inside each rep, so load drift falls on every row alike
        for rep in range(1, a.reps + 1):
            for row in rows:
                one(host, "serial", row, 1, rep, f"serial-{host}{slug(row)}-{rep}")
        for n in workers:
            for rep in range(1, a.reps + 1):
                for row in rows:
                    one(host, "mesh", row, n, rep, f"mesh-{host}{slug(row)}-{n}w-{rep}")
        meta[f"load_after_{host}"] = load1()
        summarize(out, meta, runs)
    meta["finished"] = time.strftime("%Y-%m-%dT%H:%M:%S%z")
    meta["load_end"] = load1()
    summarize(out, meta, runs)


if __name__ == "__main__":
    main()

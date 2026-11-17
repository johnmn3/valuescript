#!/usr/bin/env python3
"""harness.py — the C0 instrument (TeaVM compiler campaign, lane C0-instrument).

Contract (banked in campaign/c0-instrument.md, stable):
  run one row:
    python3 harness.py run --suite bench2 --row fib-25 --seat both \
        --build-work ~/workspace/teavm-work/instrument/build-bench2 \
        --teavm-out  ~/workspace/teavm-work/instrument/out-bench2 \
        --procs 15 --reps 5 --out <dir>
  Prints one ROW line per seat (see README in report) and writes results.json.

Statistics: per process, first rep discarded; process stat = median of the
rest. Row stat = median of per-process medians. 95% CI = seeded bootstrap
(10000 resamples) over per-process medians. PASS iff CI half-width <= 10%
of the median (gate G0.1). No best-of anywhere.

Pinning: taskset -c 2 for every measured process.
Counts (M12): process instruction count via `perf stat` when available
(else na + reason); TeaVM seat GC events/pause + heap delta from
run-harness.js; JVM seat GC count/pause parsed from -Xlog:gc output.
Allocation bytes: JVM in-program ThreadMXBean hook lands in unit 2
(bench programs print ALLOC lines; parser already accepts them).
"""
import argparse, json, math, os, random, re, shutil, statistics, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
CPU = "2"

def load1():
    with open("/proc/loadavg") as f:
        return float(f.read().split()[0])

def tool_versions():
    def v(cmd):
        try:
            out = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
            return (out.stdout + out.stderr).strip().splitlines()[0] if (out.stdout + out.stderr).strip() else "na"
        except Exception as e:
            return f"na ({e})"
    return {
        "java": v(["/home/hatch/.local/bin/java", "-version"]),
        "node": v(["node", "--version"]),
        "node26": v(["/home/hatch/.local/node-new/bin/node", "--version"]),
        "wasmtime": v(["/home/hatch/.local/bin/wasmtime", "--version"]),
        "wasm_opt": v(["wasm-opt", "--version"]),
        "python": sys.version.split()[0],
    }

ROW_RE = re.compile(r"^ROW (\S+) ([0-9.]+) (-?[0-9]+)\s*$")
ALLOC_RE = re.compile(r"^ALLOC (\S+) ([0-9]+|na)\s*$")
COUNTS_RE = re.compile(r"HARNESS-COUNTS gc_events=(\d+) gc_ms=([0-9.]+) heap_used_delta=(-?\d+)")
GC_RE = re.compile(r"GC\(\d+\) Pause .* ([0-9.]+)ms")

_perf_ok = None
def perf_instructions(cmd):
    """Run cmd under perf stat; return (instructions|None, stderr_text, stdout_text, rc)."""
    global _perf_ok
    if _perf_ok is False:
        p = subprocess.run(cmd, capture_output=True, text=True)
        return None, p.stderr, p.stdout, p.returncode
    p = subprocess.run(["perf", "stat", "-e", "instructions", "-x,", "--"] + cmd,
                       capture_output=True, text=True)
    ins = None
    for line in p.stderr.splitlines():
        parts = line.split(",")
        if len(parts) >= 3 and parts[2].strip() == "instructions" and parts[0].strip().isdigit():
            ins = int(parts[0].strip())
    if ins is None and _perf_ok is None:
        _perf_ok = False
    elif ins is not None:
        _perf_ok = True
    return ins, p.stderr, p.stdout, p.returncode

def run_process(cmd, perf=False):
    if perf:
        ins, err, out, rc = perf_instructions(cmd)
        return out, err, rc, ins
    p = subprocess.run(cmd, capture_output=True, text=True)
    return p.stdout, p.stderr, p.returncode, None

def seat_cmds(seat, suite, row, reps, build_work, teavm_out):
    warmups = "3" if seat == "jvm" else "2"
    if seat == "jvm":
        cp = os.path.join(build_work, "c", "app") + ":" + os.path.join(build_work, "lib", "*")
        main = {"bench2": "bench2", "hp": "hp", "eval": "evalbench", "app": "appbench"}[suite]
        return ["taskset", "-c", CPU, "/home/hatch/.local/bin/java", "-Xms2g", "-Xmx2g",
                "-XX:+UseParallelGC", "-Xlog:gc", "-Dclojure.compiler.direct-linking=true",
                "-cp", cp, main, str(reps), row, warmups]
    else:
        return ["taskset", "-c", CPU, "node",
                os.path.join(teavm_out, "run-harness.js"),
                os.path.join(teavm_out, "classes.wasm"), str(reps), row, warmups]

def run_row(suite, row, seat, procs, reps, build_work, teavm_out, perf=False):
    if seat == "teavm":
        shutil.copy(os.path.join(HERE, "run-harness.js"), os.path.join(teavm_out, "run-harness.js"))
    proc_medians, values, counts = [], set(), []
    failures = []
    for i in range(procs):
        l1 = load1()
        out, err, rc, ins = run_process(seat_cmds(seat, suite, row, reps, build_work, teavm_out), perf=perf)
        times = []
        alloc = None
        for line in out.splitlines():
            m = ROW_RE.match(line)
            if m and m.group(1) == row:
                times.append(float(m.group(2))); values.add(int(m.group(3)))
            a = ALLOC_RE.match(line)
            if a and a.group(1) == row and a.group(2) != "na":
                alloc = int(a.group(2))
        c = {"instructions": ins, "load1": l1, "alloc_bytes_rep": alloc}
        cm = COUNTS_RE.search(err)
        if cm:
            c.update({"gc_events": int(cm.group(1)), "gc_ms": float(cm.group(2)),
                      "heap_used_delta": int(cm.group(3))})
        if seat == "jvm":
            pauses = [float(x) for x in GC_RE.findall(out + err)]
            c.update({"gc_events": len(pauses), "gc_ms": round(sum(pauses), 1)})
        counts.append(c)
        if rc != 0 or len(times) < 2:
            failures.append({"proc": i, "rc": rc, "times": times,
                             "stderr_tail": err.strip().splitlines()[-3:]})
            continue
        proc_medians.append(statistics.median(times[1:]))  # first rep discarded
    if not proc_medians:
        return {"suite": suite, "row": row, "seat": seat, "status": "FAILED",
                "failures": failures, "values": sorted(values)}
    med = statistics.median(proc_medians)
    rng = random.Random(20261110)
    boots = []
    n = len(proc_medians)
    for _ in range(10000):
        boots.append(statistics.median(rng.choices(proc_medians, k=n)))
    boots.sort()
    lo, hi = boots[int(0.025 * len(boots))], boots[int(0.975 * len(boots)) - 1]
    half = (hi - lo) / 2.0
    return {"suite": suite, "row": row, "seat": seat, "status": "OK",
            "median_ms": round(med, 2), "ci95_lo": round(lo, 2), "ci95_hi": round(hi, 2),
            "ci95_half_ms": round(half, 2), "half_pct": round(100.0 * half / med, 2) if med else None,
            "g01_pass": bool(med and (100.0 * half / med) <= 10.0),
            "n_procs": n, "reps_per_proc": reps, "values": sorted(values),
            "value_ok": len(values) == 1, "proc_medians": [round(x, 2) for x in proc_medians],
            "counts": counts, "failures": failures}

def row_line(r):
    if r["status"] != "OK":
        return f"ROW {r['suite']} {r['row']} seat={r['seat']} status=FAILED failures={len(r.get('failures', []))} values={r.get('values')}"
    c = r["counts"][0] if r["counts"] else {}
    na = lambda x: "na" if x is None else x
    return (f"ROW {r['suite']} {r['row']} seat={r['seat']} median={r['median_ms']} "
            f"ci95_half={r['ci95_half_ms']} half_pct={r['half_pct']} n={r['n_procs']} "
            f"value={r['values']} alloc_bytes={na(c.get('alloc_bytes_rep'))} "
            f"instructions={na(c.get('instructions'))} gc_events={na(c.get('gc_events'))} "
            f"gc_ms={na(c.get('gc_ms'))} verdict={'PASS' if r['g01_pass'] else 'FAIL'}")

BENCH2_ROWS = ["reduce-map-range-1e6", "vector-conj-1e6", "hash-map-assoc-1e5",
               "fib-25", "str-join-1e5", "sort-1e5", "lazy-filter-1e6", "atom-swap-2e7"]
HP_ROWS = ["kw-invoke-arraymap", "get-arraymap", "destructure-keys", "proto-inline-mono",
           "proto-inline-poly4", "proto-extend-poly4", "satisfies?", "instance?",
           "multimethod", "ifn-megamorphic8", "apply-restfn", "call-restfn",
           "boxed-reduce-+", "prim-loop-+", "boxed-double-+", "fib-boxed-30",
           "fib-prim-30", "lazy-map-filter", "transducer-map-filter", "seq-walk-vector",
           "persistent-conj", "transient-conj", "hashmap-assoc-str", "hashmap-get-str",
           "hashset-vec-keys", "nth-count-vector", "reflective-call", "hinted-call",
           "dynamic-var-deref", "redef-var-call", "atom-swap", "str-build", "delay-deref"]
SUITE_ROWS = {"bench2": BENCH2_ROWS, "hp": HP_ROWS}
APP_PENDING = ["app-edn-json (program real in src/appbench.clj; TeaVM build pending)",
               "app-clojure-tests (harness entry pending G0.9 lane)",
               "app-cohost-battery (harness entry pending; JVM seat runner exists in-tree)",
               "app-eve-hotpath (harness entry pending; program exists in-tree)"]

def geomean(xs):
    return math.exp(sum(math.log(x) for x in xs) / len(xs)) if xs else float("nan")

def batch_cmd(seat, suite, reps, build_work, teavm_out):
    """One process runs the WHOLE suite (no only-row arg; program-default
    warmups). Per-proc cost (wasm compile / JVM start) is paid once per
    suite instead of once per row — the single-row path measured ~45 s
    wall per TeaVM proc under throttle, which made 82 row-seats x 15
    procs a ~10 h session. Statistics are unchanged: per row, the proc
    statistic is the median of its kept reps; the row statistic and CI
    are over per-proc medians, exactly as in run_row."""
    if seat == "jvm":
        cp = os.path.join(build_work, "c", "app") + ":" + os.path.join(build_work, "lib", "*")
        main = {"bench2": "bench2", "hp": "hp", "eval": "evalbench", "app": "appbench"}[suite]
        return ["taskset", "-c", CPU, "/home/hatch/.local/bin/java", "-Xms2g", "-Xmx2g",
                "-XX:+UseParallelGC", "-Xlog:gc", "-Dclojure.compiler.direct-linking=true",
                "-cp", cp, main, str(reps)]
    return ["taskset", "-c", CPU, "node",
            os.path.join(teavm_out, "run-harness.js"),
            os.path.join(teavm_out, "classes.wasm"), str(reps)]

def run_suite_batch(suite, seat, procs, reps, build_work, teavm_out):
    """Returns {row: result-dict like run_row's} for every row seen."""
    if seat == "teavm":
        shutil.copy(os.path.join(HERE, "run-harness.js"), os.path.join(teavm_out, "run-harness.js"))
    rows = SUITE_ROWS[suite]
    per_row_times = {r: [] for r in rows}
    per_row_values = {r: set() for r in rows}
    failures = []
    for i in range(procs):
        l1 = load1()
        out, err, rc, ins = run_process(batch_cmd(seat, suite, reps, build_work, teavm_out))
        seen = {}
        for line in out.splitlines():
            m = ROW_RE.match(line)
            if m and m.group(1) in per_row_times:
                seen.setdefault(m.group(1), []).append(float(m.group(2)))
                per_row_values[m.group(1)].add(int(m.group(3)))
        if rc != 0:
            failures.append({"proc": i, "rc": rc, "stderr_tail": err.strip().splitlines()[-3:]})
            continue
        for r, ts in seen.items():
            if len(ts) >= 2:
                per_row_times[r].append(statistics.median(ts[1:]))
        print(f"  batch {suite}/{seat} proc {i + 1}/{procs} rows={len(seen)} load1={l1}", flush=True)
    results = {}
    for r in rows:
        meds = per_row_times[r]
        if not meds:
            results[r] = {"suite": suite, "row": r, "seat": seat, "status": "FAILED",
                          "failures": failures, "values": sorted(per_row_values[r])}
            continue
        med = statistics.median(meds)
        rng = random.Random(20261110)
        boots = []
        n = len(meds)
        for _ in range(10000):
            boots.append(statistics.median(rng.choices(meds, k=n)))
        boots.sort()
        lo, hi = boots[int(0.025 * len(boots))], boots[int(0.975 * len(boots)) - 1]
        half = (hi - lo) / 2.0
        results[r] = {"suite": suite, "row": r, "seat": seat, "status": "OK",
                      "median_ms": round(med, 2), "ci95_lo": round(lo, 2), "ci95_hi": round(hi, 2),
                      "ci95_half_ms": round(half, 2),
                      "half_pct": round(100.0 * half / med, 2) if med else None,
                      "g01_pass": bool(med and (100.0 * half / med) <= 10.0),
                      "n_procs": n, "reps_per_proc": reps,
                      "values": sorted(per_row_values[r]),
                      "value_ok": len(per_row_values[r]) == 1,
                      "proc_medians": [round(x, 2) for x in meds],
                      "counts": [], "failures": failures}
    return results

def scoreboard(sessions, procs, reps, outdir, work_root):
    """G0.1 + G0.8 mechanics: bench2 + hp, both seats, N sessions.
    A row-seat PASSES G0.1 iff every session is OK and every session's
    half_pct <= 10. Ratios are teavm/jvm per session from session medians."""
    os.makedirs(outdir, exist_ok=True)
    all_sessions = []
    for s in range(sessions):
        sess = {"session": s + 1, "load1_start": load1(), "rows": []}
        print(f"SESSION {s + 1}/{sessions} load1={sess['load1_start']}", flush=True)
        for suite, rows in SUITE_ROWS.items():
            bw = os.path.join(work_root, f"build-{suite}")
            to = os.path.join(work_root, f"out-{suite}")
            for seat in ("jvm", "teavm"):
                by_row = run_suite_batch(suite, seat, procs, reps, bw, to)
                for row in rows:
                    res = by_row[row]
                    res["load1_start"] = load1()
                    sess["rows"].append(res)
                    print(row_line(res), flush=True)
        sess["load1_end"] = load1()
        all_sessions.append(sess)
    # aggregate
    lines = ["# Scoreboard — C0 row (plan §6.0), new harness", "",
             f"sessions={sessions} procs={procs} reps={reps}", ""]
    g01_all = True
    summary = {}
    for suite in SUITE_ROWS:
        ratios, worst = [], (None, 0.0)
        for row in SUITE_ROWS[suite]:
            per_seat = {}
            for seat in ("jvm", "teavm"):
                sres = [r for sess in all_sessions for r in sess["rows"]
                        if r["suite"] == suite and r["row"] == row and r["seat"] == seat]
                ok = bool(sres) and all(r["status"] == "OK" for r in sres)
                worst_half = max((r["half_pct"] for r in sres if r["status"] == "OK"), default=None)
                passed = ok and worst_half is not None and worst_half <= 10.0
                g01_all = g01_all and passed
                per_seat[seat] = {"sessions": sres, "g01_pass": passed, "worst_half_pct": worst_half}
            if all(per_seat[st]["sessions"] and per_seat[st]["sessions"][0]["status"] == "OK" for st in per_seat):
                med_t = statistics.median([r["median_ms"] for r in per_seat["teavm"]["sessions"] if r["status"] == "OK"])
                med_j = statistics.median([r["median_ms"] for r in per_seat["jvm"]["sessions"] if r["status"] == "OK"])
                if med_j:
                    ratios.append(med_t / med_j)
                    if med_t / med_j > worst[1]:
                        worst = (row, med_t / med_j)
            summary.setdefault(suite, {})[row] = per_seat
        g = geomean(ratios)
        lines.append(f"- {suite}: geomean {g:.3f}x HotSpot over {len(ratios)} rows; worst row {worst[0]} {worst[1]:.2f}x")
        summary[suite + "_geomean"] = g
        summary[suite + "_worst"] = worst
    lines.append(f"- G0.1 (every row, every session, half_pct <= 10): {'PASS' if g01_all else 'FAIL'}")
    lines.append("- app rows (no numbers banked until they run):")
    for a in APP_PENDING:
        lines.append(f"  - {a}")
    with open(os.path.join(outdir, "scoreboard.md"), "w") as f:
        f.write("\n".join(lines) + "\n")
    payload = {"provenance": {"versions": tool_versions(), "time_epoch": time.time(),
                              "sessions_load1": [(s["load1_start"], s["load1_end"]) for s in all_sessions]},
               "g01_pass": g01_all, "summary": summary, "sessions": all_sessions}
    with open(os.path.join(outdir, "results.json"), "w") as f:
        json.dump(payload, f, indent=1, default=str)
    print("\n".join(lines))
    print(f"SCOREBOARD {outdir}/scoreboard.md")
    return g01_all

def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("run")
    r.add_argument("--suite", default="bench2")
    r.add_argument("--row", required=True)
    r.add_argument("--seat", default="both", choices=["both", "jvm", "teavm"])
    r.add_argument("--procs", type=int, default=15)
    r.add_argument("--reps", type=int, default=5)
    r.add_argument("--perf", action="store_true")
    r.add_argument("--build-work", required=True)
    r.add_argument("--teavm-out", required=True)
    r.add_argument("--out", default=None)
    s = sub.add_parser("scoreboard")
    s.add_argument("--sessions", type=int, default=3)
    s.add_argument("--procs", type=int, default=15)
    s.add_argument("--reps", type=int, default=5)
    s.add_argument("--work-root", default=os.path.expanduser("~/workspace/teavm-work/instrument"))
    s.add_argument("--out", default=None)
    a = ap.parse_args()
    if a.cmd == "scoreboard":
        outdir = a.out or os.path.join(HERE, "results", f"scoreboard-{int(time.time())}")
        ok = scoreboard(a.sessions, a.procs, a.reps, outdir, a.work_root)
        sys.exit(0 if ok else 1)
    if a.cmd == "run":
        seats = ["jvm", "teavm"] if a.seat == "both" else [a.seat]
        results = []
        for seat in seats:
            res = run_row(a.suite, a.row, seat, a.procs, a.reps, a.build_work, a.teavm_out, perf=a.perf)
            res["load1_start"] = load1()
            results.append(res)
            print(row_line(res), flush=True)
        payload = {"provenance": {"versions": tool_versions(), "load1_end": load1(),
                                  "argv": sys.argv, "time_epoch": time.time()},
                   "results": results}
        outdir = a.out or os.path.join(HERE, "results", f"run-{int(time.time())}")
        os.makedirs(outdir, exist_ok=True)
        with open(os.path.join(outdir, "results.json"), "w") as f:
            json.dump(payload, f, indent=1)
        print(f"RESULTS {outdir}/results.json")

if __name__ == "__main__":
    main()

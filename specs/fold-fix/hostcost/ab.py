#!/usr/bin/env python3
"""ab.py — the mesh host's own cost, old host against new, on the same programs and inputs.

    ab.py <bench-dir> <old-vs-mesh> <new-vs-mesh> [reps] [rows]

<bench-dir> holds cfast, the input files and bin/<tag>.threads.wasm (the ladder's layout). Each row is one program,
one input and one worker count; every host runs it `reps` times (default 11), the hosts taking turns so drift lands
on all of them alike. The wall clock is taken around the whole process, launch to exit, under the ladder's minimal
environment (PATH and HOME). A run counts only when it exits 0 and its answer's hash equals cfast's for that input
(hello: prints its line). One line per row and host: best and median, in ms and in ns/row, and the best of the
program's own fold figure when its MAIN line carries one (vanilla's `fold-ms`, bench_stream's `workers-ms`).
AB_HOSTS=old,new,native (any of old, new, new-S, native) picks the hosts; the default is all that exist.

AB_NATIVE=<term/hosts/c/vs-mesh> adds the C host as a fourth.

rows (default all): a comma list of tag:input:workers, input `-` for a program that takes none, e.g.
`hello:-:4,van9v:m5.txt:1`. A van* tag is given the ladder's arguments (<input> 250000 phases), a bs* tag
bench_stream's (<input> <workers> 8388608 phases).

Python 3 standard library.
"""
import hashlib
import os
import re
import subprocess
import sys
import time

bench, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
reps = int(sys.argv[4]) if len(sys.argv) > 4 else 11
rows = sys.argv[5] if len(sys.argv) > 5 else "hello:-:1,hello:-:4,vanls:v500k.txt:1,vanls:v500k.txt:4,vanls:m5.txt:1,vanls:m5.txt:4"
ENV = {"PATH": os.environ["PATH"], "HOME": os.environ.get("HOME", "/")}
HOSTS = [("old", ["python3", old]), ("new", ["python3", new]), ("new -S", ["python3", "-S", new])]
if os.environ.get("AB_NATIVE"):
    HOSTS.append(("native", [os.environ["AB_NATIVE"]]))
if os.environ.get("AB_HOSTS"):
    want_hosts = [h.replace("new-S", "new -S") for h in os.environ["AB_HOSTS"].split(",")]
    HOSTS = [h for h in HOSTS if h[0] in want_hosts]
FOLD = re.compile(rb"(?:fold-ms|workers-ms) (\d+)")


def answer(out):
    keep = [ln for ln in out.split(b"\n") if ln.startswith(b"{") or ln.startswith(b"stations=")]
    return hashlib.sha256(b"".join(ln + b"\n" for ln in keep)).hexdigest()[:16]


def run(cmd):
    a = time.perf_counter()
    p = subprocess.run(cmd, env=ENV, cwd=os.path.join(bench, "bin"), stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    return (time.perf_counter() - a) * 1000.0, p


def load1():
    with open("/proc/loadavg") as f:
        return f.read().split()[0]


def stats(ms):
    ms = sorted(ms)
    return ms[0], ms[len(ms) // 2]


print(f"ab.py {time.strftime('%Y-%m-%d %H:%M:%S %Z')} reps={reps} load1={load1()} python={sys.version.split()[0]}")
for row in rows.split(","):
    tag, inp, w = row.split(":")
    data = None if inp == "-" else os.path.join(bench, inp)
    nrows = 0
    want = None
    if data:
        with open(data, "rb") as f:
            nrows = sum(chunk.count(b"\n") for chunk in iter(lambda: f.read(1 << 20), b""))
        ref = []
        for _ in range(reps):
            ms, p = run([os.path.join(bench, "cfast"), data, "--workers", w])
            ref.append(ms)
            want = answer(p.stdout)
        b, m = stats(ref)
        print(f"{tag:8} {inp:10} {w}w  {'cfast':7} best {b:7.1f} ms  median {m:7.1f} ms  {b * 1e6 / nrows:6.1f} ns/row  hash {want}")
    if data is None:
        args = []
    elif tag.startswith("bs"):
        args = [data, w, "8388608", "phases"]
    else:
        args = [data, "250000", "phases"]
    times = {name: [] for name, _ in HOSTS}
    folds = {name: [] for name, _ in HOSTS}
    bad = {name: 0 for name, _ in HOSTS}
    for _ in range(reps):
        for name, head in HOSTS:
            ms, p = run(head + [os.path.join(bench, "bin", tag + ".threads.wasm"), "--workers", w, "--"] + args)
            ok = p.returncode == 0 and (answer(p.stdout) == want if data else p.stdout.strip() != b"")
            if ok:
                times[name].append(ms)
                f = FOLD.search(p.stdout)
                if f:
                    folds[name].append(int(f.group(1)))
            else:
                bad[name] += 1
    for name, _ in HOSTS:
        if not times[name]:
            print(f"{tag:8} {inp:10} {w}w  {name:7} NO GOOD RUN ({bad[name]} failed)")
            continue
        b, m = stats(times[name])
        per = f"  {b * 1e6 / nrows:6.1f} ns/row" if nrows else ""
        fold = f"  fold {min(folds[name])} ms" if folds[name] else ""
        print(f"{tag:8} {inp:10} {w}w  {name:7} best {b:7.1f} ms  median {m:7.1f} ms{per}{fold}  good {len(times[name])}/{reps}")
print(f"done load1={load1()}")

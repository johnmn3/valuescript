#!/usr/bin/env python3
"""rebuild.py — ruling 2's cost: a fresh engine replaying a journal of n inputs, to its ready mark.
    python3 vs/repl/bench/rebuild.py [repl.wasm]          (REPL-DECISIONS.md §6.2)
The journal is the session grow.py builds (defn + def pairs), one input per form, as vs-repl writes it."""
import os, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.realpath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, ".."))
import engine  # noqa: E402
wasm = sys.argv[1] if len(sys.argv) > 1 else engine.program("repl")
d = tempfile.mkdtemp(prefix="vs-repl-rebuild-")
def rec(*fields):
    return "".join("%d:%s" % (len(f.encode()), f) for f in fields)
print("inputs  journal-bytes  rebuild (median of 3)")
for n in (0, 10, 50, 100, 200, 400):
    inputs = [f"(defn f{k} [x] (+ x {k}))" if k % 2 == 0 else f"(def v{k} (f{k-1} {k}))" for k in range(n)]
    j = os.path.join(d, "journal-%d" % n)
    open(j, "w").write("".join(rec("main", "user", t) for t in inputs))
    times = []
    for _ in range(3):
        env = {"VS_REPL_HOST": "1", "VS_REPL_JOURNAL": os.path.join(d, "out"), "VS_REPL_REPLAY": j}
        cmd = engine.command("wasmtime", wasm, env)
        t0 = time.perf_counter()
        p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        buf = b""
        while b"vsrepl:ready:" not in buf:
            chunk = p.stdout.read1(4096)
            if not chunk:
                break
            buf += chunk
        times.append((time.perf_counter() - t0) * 1000)
        p.kill(); p.wait()
    ok = "ok" if (b"vsrepl:ready:%d" % n) in buf else "no ready mark: %r" % buf[:80]
    print(f"{n:6d}  {os.path.getsize(j):13d}  {sorted(times)[1]:8.0f} ms  {ok}")

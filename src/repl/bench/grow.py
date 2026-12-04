#!/usr/bin/env python3
"""grow.py — option (a)'s cost: one input = `vs compile` of the whole session so far + `wasmtime run` of it.
    python3 vs/repl/bench/grow.py          (REPL-DECISIONS.md §1.2)"""
import os, subprocess, tempfile, time
VS = os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "..", "..", "bin", "vs")
R = ["wasmtime", "run", "-W", "threads=y", "-W", "shared-memory=y", "-W", "exceptions=y", "-W", "max-wasm-stack=67108864", "--dir", ".::/"]
d = tempfile.mkdtemp(prefix="vs-repl-grow-")
print("forms  source-bytes  compile+link   run    per input")
for n in (1, 10, 25, 50, 100, 200, 400):
    src = "".join(f"(defn f{k} [x] (+ x {k}))\n(def v{k} (f{k} {k}))\n" for k in range(n // 2 or 1)) + f"(println (+ v0 {n}))\n"
    open(os.path.join(d, "s.vs"), "w").write(src)
    t0 = time.perf_counter(); c = subprocess.run([VS, "compile", "s.vs", "-o", "s.wasm"], capture_output=True, cwd=d); t1 = time.perf_counter()
    r = subprocess.run(R + ["s.wasm"], capture_output=True, cwd=d); t2 = time.perf_counter()
    ok = "ok" if c.returncode == 0 and r.returncode == 0 else f"rc {c.returncode}/{r.returncode}"
    print(f"{src.count(chr(10)):5d}  {len(src):12d}  {(t1-t0)*1000:9.0f} ms {(t2-t1)*1000:5.0f} ms {(t2-t0)*1000:7.0f} ms  {ok}")

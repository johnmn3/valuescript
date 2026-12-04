#!/usr/bin/env python3
"""boot.py <module.wasm> [args…] — median cold boot of `wasmtime run` (5 runs; CACHE=n for an uncached run).
    (REPL-DECISIONS.md §1.1)"""
import os, statistics, subprocess, sys, time
R = ["wasmtime", "run", "-C", "cache=" + os.environ.get("CACHE", "y"), "-W", "threads=y", "-W", "shared-memory=y",
     "-W", "exceptions=y", "-W", "max-wasm-stack=67108864", "--dir", ".::/"]
xs = []
for _ in range(5):
    t0 = time.perf_counter(); subprocess.run(R + sys.argv[1:], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); xs.append(time.perf_counter() - t0)
print(f"median {statistics.median(xs)*1000:.0f} ms (min {min(xs)*1000:.0f}, max {max(xs)*1000:.0f}, n=5)")

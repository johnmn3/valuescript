#!/usr/bin/env python3
"""apply_rowmap_core.py <vs-root> — RACE-NK R1, the core half of ROWMAP: core.vs declares rt-row-map (the program_runtime
row apply_rowmap_rt.py adds), so the analyzer's ROW helper text resolves vs.core/rt-row-map as it resolves
vs.core/rt-struct-get. Nothing in core.vs calls it."""
import sys, pathlib
p = pathlib.Path(sys.argv[1]) / "src/vs/core.vs"; t = p.read_text()
MARK = ";; RACE-NK-ROWMAP (box 2026-11-16)"
if MARK in t: print("apply_rowmap_core: already applied"); sys.exit(0)
old = "(declare rt-scatn)   ;; PAIR12-STRN (box 2026-11-16)"
if t.count(old) != 1: sys.exit("apply_rowmap_core: rt-scatn declare anchor missing")
t = t.replace(old, old + "\n(declare rt-row-map)   " + MARK + ": the ROW helpers' result map (race-nk/r1)")
p.write_text(t); print("apply_rowmap_core: declare rt-row-map")

#!/usr/bin/env python3
"""apply_numarity_core.py <vs-root> — RACE-NK R4 NUMARITY (box 2026-11-16): the fold names' exact 5- to 8-operand rows,
nested as the 3- and 4-operand rows are (core.vs's AEGIS-bake rows; boot.vs $st_pfind finds an exact row before the
spread row). MEASURED (probe plusp.vs, R3 pair, 1,000 calls, warm median): (+ a x y z w) over generic values 25.1–25.7 µs
a call through the spread row (rest vector, then num-fold) against 2.8 written nested; (+ a x y) 1.0–1.2 (its exact row).
Lib members (core-set.tsv: a name a later landing adds stays lib until a re-measure keeps it), as the 3- and 4-operand
rows are."""
import sys, pathlib
p = pathlib.Path(sys.argv[1]) / "src/vs/core.vs"; t = p.read_text()
MARK = ";; RACE-NK-R4 NUMARITY"
if MARK in t: print("apply_numarity_core: already applied"); sys.exit(0)
anchor = """(defn prog--vs-core--num-max--4 [a b c d]
  (num-max (num-max (num-max a b) c) d))
"""
if t.count(anchor) != 1: sys.exit(f"apply_numarity_core: anchor found {t.count(anchor)}x")
ps = "abcdefgh"
rows = [";; RACE-NK-R4 NUMARITY (box 2026-11-16; race-nk/r4/apply_numarity_core.py): the exact 5- to 8-operand rows, nested",
        ";; as the 3- and 4-operand rows above — MEASURED (+ a x y z w) 25.1–25.7 µs a call by the spread row, 2.8 nested"]
for nm in ["num-add", "num-sub", "num-mul", "num-div", "num-addp", "num-subp", "num-mulp", "num-max", "num-min"]:
    for n in range(5, 9):
        body = f"({nm} a b)"
        for c in ps[2:n]: body = f"({nm} {body} {c})"
        rows.append(f"(defn prog--vs-core--{nm}--{n} [{' '.join(ps[:n])}]\n  {body})\n")
t = t.replace(anchor, anchor + "\n" + "\n".join(rows))
p.write_text(t); print("apply_numarity_core: 36 exact rows (5–8 operands) for the nine fold names")

#!/usr/bin/env python3
"""apply_strn_core.py <vs-root> — PAIR 12 (box 2026-11-16, parent 1:18 AM "build str of N parts as a single string
allocation"), the core.vs half. prog--str--3..8 were left-nested rt-scat chains: N-1 joins, each a staging buffer, a
fresh leaf and a free, and N-2 intermediate leaves the form's scope then tosses (MEASURED pair 11: an 8-part entry string
14.6 us, the allocation + scope cost ~1-1.4 us a block). Now each is ONE vs.core/rt-scatn call (program_runtime.vs
scatn, apply_strn_rt.py): the parts rendered as before (rt-text? or prog-h-str1n), the unused slots "" — one staging
buffer, one leaf. rt-scatn takes 8 fixed parameters (the limit). prog--str--1/2 and the variadic arm are unchanged."""
import sys, pathlib, re
p = pathlib.Path(sys.argv[1]) / "src/vs/core.vs"; t = p.read_text()
MARK = ";; PAIR12-STRN (box 2026-11-16)"
if MARK in t: print("apply_strn_core: already applied"); sys.exit(0)
def part(v): return f"(if (rt-text? {v}) {v} (prog-h-str1n {v}))"
names = "abcdefgh"
for n in range(3, 9):
    vs = names[:n]
    pat = re.compile(r"^\(defn prog--str--%d \[%s\] .*\)$" % (n, " ".join(vs)), re.M)
    m = pat.findall(t)
    if len(m) != 1: sys.exit(f"apply_strn_core: prog--str--{n} anchor found {len(m)}x")
    args = " ".join(part(v) for v in vs) + ' ""' * (8 - n)
    new = f"(defn prog--str--{n} [{' '.join(vs)}] (rt-scatn {args}))"
    if n == 3: new = MARK + ": str/3..8 are ONE rt-scatn (one staging buffer, one leaf); see pair12/apply_strn_core.py\n" + new
    t = pat.sub(lambda _m: new, t, count=1)
old = "(declare rt-root-with-meta rt-roster rt-scat rt-seal-eq rt-seq-from rt-seq-from-raw rt-seq-mark)"
if t.count(old) != 1: sys.exit("apply_strn_core: declare anchor missing")
t = t.replace(old, old + "\n(declare rt-scatn)   " + MARK)
p.write_text(t); print("apply_strn_core: prog--str--3..8 -> rt-scatn; declare rt-scatn")

#!/usr/bin/env python3
"""apply_row.py <vs-root> — splice arm R (the ROW lane) into a tree's analyzer.vs.

Run AFTER fermi's apply_fix.py: the tree's analyzer.vs must already carry the pair-6 F6 DIRECT
region (f6-direct-emit-a / f6-direct-arm-a / f6-direct-top). Idempotent: the fragment
(fragments/row_templates.vs + fragments/analyzer_row.vs) is inserted once, before
f6-direct-emit-a; the two call patches are located by anchors whose counts are asserted —
an anchor missing or ambiguous stops the run before anything is written. Prints analyzer.vs's
sha256 before and after.
"""
import hashlib, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
root = sys.argv[1]


def sha(b): return hashlib.sha256(b).hexdigest()[:16]


def one(text, needle, what):
    n = text.count(needle)
    if n != 1:
        sys.exit(f"ANCHOR {what}: {n} occurrences of {needle[:70]!r} (want 1)")
    return text.index(needle)


def frag(name): return open(os.path.join(HERE, "fragments", name)).read()


p = os.path.join(root, "src/vs/analyzer.vs")
a0 = open(p).read()
a = a0

if a.count("ARM R — THE ROW") == 0:
    s = one(a, "(defn f6-direct-emit-a [site cx]\n", "emit-a defn (insert point)")
    a = a[:s] + frag("row_templates.vs") + "\n" + frag("analyzer_row.vs") + "\n" + a[s:]
one(a, "ARM R — THE ROW", "row fragment present")

old_call = "(f6-direct-emit-a site cx)"
new_call = "(let [r__row (f6-row-emit site cx)] (if (nil? r__row) (f6-direct-emit-a site cx) r__row))"
if a.count(new_call) == 0:
    one(a, old_call, "arm-a emit call")
    a = a.replace(old_call, new_call)
one(a, new_call, "arm-a row call")

old_top = "w2 (f6-direct-walk w cx)"
new_top = "w2 (f6-row-top form w cx)"
if a.count(new_top) == 0:
    one(a, old_top, "f6-direct-top walk call")
    a = a.replace(old_top, new_top)
one(a, new_top, "f6-direct-top row call")

if a != a0:
    open(p, "w").write(a)
print(f"src/vs/analyzer.vs: {sha(a0.encode())} -> {sha(a.encode())} "
      f"({'changed' if a != a0 else 'same'}, {len(a) - len(a0):+d} B)")

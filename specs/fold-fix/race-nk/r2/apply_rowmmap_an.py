#!/usr/bin/env python3
"""apply_rowmmap_an.py <vs-root> — RACE-NK R2, the analyzer half: ROWMMAP. The ROW helpers' __row-unit maps each block of
its byte range over its window through the eve-mmap doorbell (vs/hosts/eve-mmap/NOTES.md op 10 MAP-RANGE, served by
`vs-embed mesh` and by vs-mesh under VS_MESH_MMAP=1) instead of reading it with wasi/pread!, when the host announces the
doorbell (VS_EVE_DOORBELL = 2147418112 in the environment) and the range's path is absolute; any refusal (no doorbell, a
relative path, an errno from the host) reads the block with wasi/pread! exactly as before. The block is mapped at the
first 64 KiB-aligned address of the window's data area from the 4 KiB page holding its start; a mapped block is at most
the window's block size less 16 KiB, so the map, the scan's word reads past its end and the appended newline stay inside
the window. MEASURED (race-nk LOG, 3:26 PM): the hand pair at m5 4w, bench_mmap workers-ms 82-89 (no populate) against
bench_stream 111-124 (pread). Adds two helper forms (__row-db, __row-dbmap) before __row-unit; the text gains string
literals, escaped in the pieces."""
import sys, pathlib, re
p = pathlib.Path(sys.argv[1]) / "src/vs/analyzer.vs"; t = p.read_text()
MARK = ";; RACE-NK-R2 (box 2026-11-16)"
if MARK in t: print("apply_rowmmap_an: already applied"); sys.exit(0)
here = pathlib.Path(__file__).resolve().parent
new = (here / "r2_unit.vs").read_text().strip().split("\n")
assert len(new) == 3 and new[0].startswith("(def __row-db ") and new[2].startswith("(defn __row-unit ")
pat = re.compile(r'\(def rd-tpl-(\d+) "((?:[^"\\]|\\.)*)"\)')
ms = list(pat.finditer(t))
n0 = len(ms)
if [int(m.group(1)) for m in ms] != list(range(n0)) or n0 not in (21, 22): sys.exit("apply_rowmmap_an: rd-tpl pieces not found in order")
unesc = lambda s: s.replace('\\"', '"').replace('\\\\', '\\')
txt = "".join(unesc(m.group(2)) for m in ms)
i = txt.index("(defn __row-unit ")
d = 0; j = i
while True:
    c = txt[j]
    if c == '(': d += 1
    elif c == ')':
        d -= 1
        if d == 0: break
    j += 1
old_unit = txt[i:j + 1]
if "wasi/pread! fd pos d want" not in old_unit: sys.exit("apply_rowmmap_an: __row-unit is not R1's")
txt = txt[:i] + new[0] + " " + new[1] + " " + new[2] + txt[j + 1:]
d = 0; tops = 0; ins = False; k = 0
while k < len(txt):
    c = txt[k]
    if ins:
        if c == '\\': k += 2; continue
        if c == '"': ins = False
    elif c == '"': ins = True
    elif c == '(':
        if d == 0: tops += 1
        d += 1
    elif c == ')': d -= 1
    k += 1
if d != 0 or tops != 16: sys.exit(f"apply_rowmmap_an: depth {d}, {tops} top-level forms (want 0, 16)")
esc = lambda s: s.replace('\\', '\\\\').replace('"', '\\"')
pieces = []; rest = txt
while rest:
    if len(rest) <= 600: pieces.append(rest); break
    k = rest.rfind(' ', 0, 600)
    pieces.append(rest[:k + 1]); rest = rest[k + 1:]
if len(pieces) > 23: sys.exit(f"apply_rowmmap_an: {len(pieces)} pieces")
defs = "".join(f'(def rd-tpl-{q} "{esc(pc)}")\n' for q, pc in enumerate(pieces))
out = t[:ms[0].start()] + defs.rstrip("\n") + t[ms[-1].end():]
# rd-helper-text names every piece: rebuild its last cat4 row for the count
ht = re.search(r'\(defn rd-helper-text \[\] .*\)\n', out)
if not ht: sys.exit("apply_rowmmap_an: rd-helper-text not found")
names = [f"rd-tpl-{q}" for q in range(len(pieces))]
pad = lambda xs: xs + ['""'] * (4 - len(xs))
groups = [names[q:q + 4] for q in range(0, len(names), 4)]
cat = lambda xs: "(rd-cat4 " + " ".join(pad(xs)) + ")"
lvl1 = [cat(g) for g in groups]
lvl2 = [cat(lvl1[q:q + 4]) for q in range(0, len(lvl1), 4)]
body = cat(lvl2) if len(lvl2) > 1 else lvl2[0]
out = out[:ht.start()] + f"(defn rd-helper-text [] {body})\n" + out[ht.end():]
a = ";; the streamed fold's helper defns as text"
if out.count(a) != 1: sys.exit("apply_rowmmap_an: comment anchor missing")
out = out.replace(a, MARK + ": ROWMMAP — __row-unit maps its blocks through the eve-mmap doorbell when the host serves it; race-nk/r2/apply_rowmmap_an.py\n" + a)
p.write_text(out); print(f"apply_rowmmap_an: ROWMMAP; helper text {len(txt)} chars in {len(pieces)} pieces")

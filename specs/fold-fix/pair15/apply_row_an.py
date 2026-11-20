#!/usr/bin/env python3
"""apply_row_an.py <vs-root> — RACE-NK R1, the analyzer half: two edits to the ROW helper text (rd-tpl-0..20, read back
whole by the compiler's reader at the site), the text re-cut into pieces of at most 600 characters as before.
  ROWK1   __row-try cuts the lines' bytes into one unit per worker (k0 = nw) where it cut 2·nw. MEASURED on pair 13
          (probe race-nk/probes/p1.vs, the helpers verbatim + an instrumented __row-try, idle box): v500k 4 workers fold
          29 -> 22 ms; m5 4 workers under load 238/259 -> 157/216 ms in alternating pairs. Each unit takes a fresh
          window (an 8 MiB data block read into untouched pages); the second unit per worker added an off-CPU gap of
          ~3.5 ms at v500k and ~25 ms at m5 (perf, race-nk/LOG.md).
  ROWMAP  __row-map asks vs.core/rt-row-map (program_runtime, apply_rowmap_rt.py) for the map when the site's init is
          empty, and keeps its assoc! chain for any other init and for the row's refusals (it answers 0, not a map)."""
import sys, pathlib, re
p = pathlib.Path(sys.argv[1]) / "src/vs/analyzer.vs"; t = p.read_text()
MARK = ";; RACE-NK-R1 (box 2026-11-16)"
if MARK in t: print("apply_row_an: already applied"); sys.exit(0)
pat = re.compile(r'\(def rd-tpl-(\d+) "((?:[^"\\]|\\.)*)"\)')
ms = list(pat.finditer(t))
if [int(m.group(1)) for m in ms] != list(range(21)): sys.exit("apply_row_an: rd-tpl-0..20 not found in order")
txt = "".join(m.group(2) for m in ms)
if '"' in txt or '\\' in txt: sys.exit("apply_row_an: helper text carries quotes/escapes (re-cut would need them)")
def sub1(a, b):
    global txt
    if txt.count(a) != 1: sys.exit(f"apply_row_an: anchor x{txt.count(a)}: {a[:60]}")
    txt = txt.replace(a, b)
sub1("k0 (if (< nw 2) 1 (* 2 nw))", "k0 (if (< nw 2) 1 nw)")
sub1("(defn __row-map [w m0] (let [tb (+ w 128)",
     "(defn __row-map [w m0] (let [r (if (= (count m0) 0) (vs.core/rt-row-map w) nil)] (if (map? r) r (let [tb (+ w 128)")
sub1("(persistent! m))))) (defn __row-try", "(persistent! m))))))) (defn __row-try")
# the text must read as the same 14 top-level forms
d = 0; tops = 0
for ch in txt:
    if ch == '(':
        if d == 0: tops += 1
        d += 1
    elif ch == ')':
        d -= 1
        if d < 0: sys.exit("apply_row_an: unbalanced")
if d != 0 or tops != 14: sys.exit(f"apply_row_an: depth {d}, {tops} top-level forms (want 0, 14)")
# re-cut: pieces of <= 600 characters, cut at spaces; 21 pieces, or one more (rd-tpl-21) wired into rd-helper-text
pieces = []; rest = txt
while rest:
    if len(rest) <= 600: pieces.append(rest); break
    k = rest.rfind(' ', 0, 600)
    pieces.append(rest[:k + 1]); rest = rest[k + 1:]
if len(pieces) > 22: sys.exit(f"apply_row_an: {len(pieces)} pieces")
out = t[:ms[0].start()]
for i, pc in enumerate(pieces[:21]):
    out += f'(def rd-tpl-{i} "{pc}")'
    out += t[ms[i].end():ms[i + 1].start()] if i < 20 else ""
if len(pieces) == 22:
    out += f'\n(def rd-tpl-21 "{pieces[21]}")'
out += t[ms[20].end():]
if len(pieces) == 22:
    old = '(rd-cat4 rd-tpl-20 "" "" "")'
    if out.count(old) != 1: sys.exit("apply_row_an: rd-helper-text anchor missing")
    out = out.replace(old, '(rd-cat4 rd-tpl-20 rd-tpl-21 "" "")')
note = ("\n" + MARK + ": ROWK1 (one unit per worker) + ROWMAP (__row-map asks vs.core/rt-row-map first); "
        "race-nk/r1/apply_row_an.py\n")
a = ";; the streamed fold's helper defns as text"
if out.count(a) != 1: sys.exit("apply_row_an: comment anchor missing")
out = out.replace(a, note.strip() + "\n" + a)
p.write_text(out); print(f"apply_row_an: ROWK1 + ROWMAP; helper text {len(txt)} chars in {len(pieces)} pieces")

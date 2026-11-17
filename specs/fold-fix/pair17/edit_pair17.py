#!/usr/bin/env python3
"""Pair 17 v1.1 — hash at the delimiter (analyzer.vs rd-tpl-9 + rd-tpl-10).
Edit 1 (rd-tpl-9): the scan fast path stops accumulating the name hash per word
  (removes the serial multiply from the scan's critical path); h passes through.
Edit 2 (rd-tpl-10): one binding inserted before hw recomputes h over the name's
  full words [lstart, p) from seed 0 — bit-identical to the old accumulation.
Both edits are exact-string replacements inside the named template defs only,
count-checked: anything other than exactly 1 occurrence each = hard stop.
Usage: edit_pair17.py <path-to-analyzer.vs>"""
import re, sys

path = sys.argv[1]
src = open(path).read()

def tpl_span(src, n):
    m = re.search(r'\(def rd-tpl-%d "' % n, src)
    if not m: raise SystemExit(f"rd-tpl-{n} not found")
    i = m.end()
    while True:
        c = src[i]
        if c == '\\': i += 2; continue
        if c == '"': break
        i += 1
    return m.start(), i  # span of the def's string content region start..closing quote

def replace_in_tpl(src, n, old, new):
    a, b = tpl_span(src, n)
    seg = src[a:b]
    cnt = seg.count(old)
    if cnt != 1:
        raise SystemExit(f"rd-tpl-{n}: expected exactly 1 occurrence, found {cnt}: {old[:60]}...")
    seg = seg.replace(old, new)
    return src[:a] + seg + src[b:]

# Edit 1 — rd-tpl-9 fast-path recur: drop the per-word hash multiply.
src = replace_in_tpl(src, 9,
    "(recur lstart (unchecked-add p 8) (unchecked-multiply (bit-xor h wd) kmul) rows -1 0 0 0 -1 ntop)",
    "(recur lstart (unchecked-add p 8) h rows -1 0 0 0 -1 ntop)")

# Edit 2 — rd-tpl-10: insert the h-recompute binding immediately before the hw binding.
src = replace_in_tpl(src, 10,
    ") hw (unchecked-multiply (bit-xor h (bit-and wd",
    ") h (loop [q lstart hh 0] (if (< q p) (recur (unchecked-add q 8) (unchecked-multiply (bit-xor hh (mmap/i64 (unchecked-add b q))) kmul)) hh)) hw (unchecked-multiply (bit-xor h (bit-and wd")

open(path, 'w').write(src)
print("PAIR17-EDIT-OK")

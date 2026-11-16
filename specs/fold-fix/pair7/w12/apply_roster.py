#!/usr/bin/env python3
# apply_roster.py — the W12FIX2 roster row, as specified in
# core_vars_fold_cache_arm_row.md. core_vars.vs is not minted.
# Usage: python3 apply_roster.py <vs-root>
import hashlib, os, sys

root = sys.argv[1]
path = os.path.join(root, "src/vs/core_vars.vs")
old = (
    '   "fold"\n'
    '   "split"\n'
    '   ;; CC-STREAM / CC-WAIT (2026-10-11): the stream and waitable-set names are rostered once, in the UP1 FINISH\n'
)
new = (
    '   "fold"\n'
    '   "split"\n'
    '   ;; W12 (2026-11-13, roster row landed via W12FIX2): the content cache\'s arming\n'
    '   ;; root. `fold-cache-arm!` is defined in core.vs (with prog-h-fold-cache and\n'
    '   ;; the consult inside prog-h-fold-slices) but was never rostered, so no\n'
    '   ;; compiled program could resolve it and the production core image dropped\n'
    '   ;; the whole surface (pair-6 core names: fold-cache-arm! 0 hits, measured\n'
    '   ;; W12FIX 2026-11-14). Roster-only name: not in intern.vs\'s band.\n'
    '   "fold-cache-arm!"\n'
    '   ;; CC-STREAM / CC-WAIT (2026-10-11): the stream and waitable-set names are rostered once, in the UP1 FINISH\n'
)
text = open(path).read()
if text.count(new) == 1 and text.count('"fold-cache-arm!"') == 1:
    print(f"core_vars.vs: already rostered fold-cache-arm!")
    sys.exit(0)
if text.count(old) != 1:
    sys.exit(f"ANCHOR fold/split row: {text.count(old)} occurrences (want 1)")
out = text.replace(old, new, 1)
if out.count('"fold-cache-arm!"') != 1:
    sys.exit("ABORT: fold-cache-arm! count is not 1 after the splice")
open(path, "w").write(out)
print("core_vars.vs: %s -> %s (fold-cache-arm! rostered)" % (
    hashlib.sha256(text.encode()).hexdigest()[:16],
    hashlib.sha256(out.encode()).hexdigest()[:16]))

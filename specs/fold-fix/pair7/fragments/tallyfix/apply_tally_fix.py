#!/usr/bin/env python3
"""apply_tally_fix.py <vs-root> [--reverse] — TALLYFIX (2026-11-15, box).

tally.vs tl_zp_drain: the leftover loop `ll` popped a leftover chunk's entries under the guard
(wasm/= n 0). A chunk holding entries never popped (n stays, loop repeats) and an empty one went to
n = -1 (never zero again): either way `ll` spins forever on ANY leftover. Leftovers appear once the
shared zero queue is full (TALLY_ZQ_CAP 131070 words = 65535 [off][epoch] entries), i.e. a scope close
that releases more than 65535 values — measured: a form's (cs/split-lines s) of 65,600 lines (65,000
closes in ~2 ms). Fix: pop while n != 0. Anchor-checked, idempotent, --reverse restores the pin."""
import hashlib, sys
root = sys.argv[1]; rev = '--reverse' in sys.argv
p = root + '/src/vs/kernel/wasm/tally.vs'
OLD = """             (wasm/set! n (wasm/i32-load (wasm/+ left 4) :memory data))
             (wasm/when (wasm/= n 0)
               (wasm/set! n (wasm/- n 1))"""
NEW = """             (wasm/set! n (wasm/i32-load (wasm/+ left 4) :memory data))
             ;; TALLYFIX 2026-11-15: pop while the leftover chunk HOLDS entries (n != 0). The guard read (= n 0),
             ;; so a non-empty chunk never popped and an empty one went to n = -1: `ll` spun forever on any
             ;; leftover. Leftovers appear once the zero queue is full (TALLY_ZQ_CAP 131070 words = 65535
             ;; [off][epoch] entries): a scope close releasing > 65535 values (split-lines past 65536 lines).
             (wasm/when (wasm/not= n 0)
               (wasm/set! n (wasm/- n 1))"""
s = open(p).read(); h0 = hashlib.sha256(s.encode()).hexdigest()[:16]
a, b = (NEW, OLD) if rev else (OLD, NEW)
if s.count(b) == 1 and s.count(a) == 0:
    print('tally.vs: %s already %s' % (h0, 'reversed' if rev else 'applied')); sys.exit(0)
if s.count(a) != 1: sys.exit('tally.vs: anchor count %d (want 1) — not the pin this fix was written against' % s.count(a))
s = s.replace(a, b); open(p, 'w').write(s)
print('tally.vs: %s -> %s (%s)' % (h0, hashlib.sha256(s.encode()).hexdigest()[:16], 'reversed' if rev else 'applied'))

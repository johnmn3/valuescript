#!/usr/bin/env python3
"""mintoff_instr.py <boot.vs> — DIAGNOSTIC (never landed): every `(lk_mintoff L)` call site in boot.vs becomes
`(lk_mintoff_at L <site> <a> <b> <c>)`, which prints `MINTOFF <site> <a> <b> <c>` on stderr the first time the core walk's
mint rule goes off, then turns it off as before. Sites: 1 lk_mttext (an unknown minted text: a = key) · 2 the mint's cid
unknown (a = g, b = j) · 3 lk_aicall, a chain called with no params (a = f, b = x, c = np) · 4 lk_aicall, a chain's cid of
another kind (a = f the caller, b = x the chain, c = the cid's tag)."""
import re, sys
p = sys.argv[1]; s = open(p).read()
lines = s.split('\n')
calls = [i for i, l in enumerate(lines) if '(lk_mintoff L)' in l and 'defn' not in l]
assert len(calls) == 4, calls
args = ['1 key 0 0', '2 g j 0', '3 f x np', '4 f x t']
for i, a in zip(calls, args):
    assert lines[i].count('(lk_mintoff L)') == 1, lines[i]
    lines[i] = lines[i].replace('(lk_mintoff L)', '(lk_mintoff_at L %s)' % a)
s = '\n'.join(lines)
anchor = '     (wasm/defn- lk_mintoff {:return :none :raw-memory true} [L]'
assert s.count(anchor) == 1
fn = '''     (wasm/defn- lk_mintoff_at {:return :none :raw-memory true} [L s a b2 c]
       (wasm/let [x 0 p 0 b 0]
         (wasm/set! x (wasm/i32-load L :offset 104))
         (wasm/when (wasm/zero? (wasm/i32-load x))
           (wasm/set! b (lk_alloc L 96))
           (wasm/i64-store b (wasm/i64-const "0x2046464f544e494d"))   ;; "MINTOFF "
           (wasm/set! p (put_dec (wasm/+ b 8) s))
           (wasm/i32-store8 p 32)
           (wasm/set! p (put_dec (wasm/+ p 1) a))
           (wasm/i32-store8 p 32)
           (wasm/set! p (put_dec (wasm/+ p 1) b2))
           (wasm/i32-store8 p 32)
           (wasm/set! p (put_dec (wasm/+ p 1) c))
           (wasm/i32-store8 p 10)
           (lk_err L b (wasm/- (wasm/+ p 1) b)))
         (lk_mintoff L)))
'''
s = s.replace(anchor, fn + anchor)
open(p, 'w').write(s)
print('MINTOFF-INSTR-OK', [i + 1 for i in calls])

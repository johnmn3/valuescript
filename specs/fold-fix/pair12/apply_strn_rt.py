#!/usr/bin/env python3
"""apply_strn_rt.py <program_runtime.vs> — PAIR 12, the runtime half: scatn, exported as prog:vs.core/rt-scatn, joins
up to 8 parts into ONE leaf: each part through coerce_str (as scat's two), the lengths summed, one staging buffer
(rpl_put each part, leaf_of_buf, the buffer freed) — or, past the largest bitmap class, one big leaf with the parts
copied straight in (scat's own two arms). 8 fixed parameters."""
import sys, pathlib
p = pathlib.Path(sys.argv[1]); t = p.read_text()
MARK = ";; PAIR12-STRN (box 2026-11-16)"
if MARK in t: print("apply_strn_rt: already applied"); sys.exit(0)
anchor = '     (wasm/defn f1202 {:export "prog:vs.core/rt-scat"} [a b] (scat a b))\n'
if t.count(anchor) != 1: sys.exit("apply_strn_rt: rt-scat export anchor missing")
P = "abcdefgh"
lets = " ".join(f"s{x} 0 l{x} 0" for x in P)
co = "\n".join(f"         (wasm/set! s{x} (coerce_str {x}))\n         (wasm/set! l{x} (kernel/string_length s{x}))" for x in P)
tot = "l" + P[0]
for x in P[1:]: tot = f"(wasm/+ {tot} l{x})"
big = "\n".join(f"           (wasm/set! w (put_str (wasm/+ stg 24) w s{x} l{x}))" for x in P)
small = "\n".join(f"         (wasm/set! w (rpl_put 1 stg w s{x} 0 l{x}))" for x in P)
new = f"""{anchor}     {MARK}: `str` of 3..8 parts as ONE leaf (core.vs prog--str--3..8; pair12/apply_strn_core.py). The
     ;; parts as scat renders them (coerce_str); "" fills an unused slot. One staging buffer and one leaf for the whole
     ;; string, where the left-nested scat chain made N-1 of each plus N-2 intermediate leaves for the scope to toss.
     (wasm/defn scatn {{:export "prog:vs.core/rt-scatn"}} [a b c d e f g h]
       (wasm/let [{lets} n 0 stg 0 w 0 r 0]
{co}
         (wasm/set! n {tot})
         (wasm/when (wasm/>u (wasm/+ n 24) 10240)
           (wasm/set! stg (leaf_big n))
{big}
           (wasm/return (leaf_seal stg)))
         (wasm/set! stg (alloc_sized (wasm/+ n 1)))
{small}
         (wasm/set! r (leaf_of_buf stg w))
         (free_sized stg (wasm/+ n 1))
         r))
"""
p.write_text(t.replace(anchor, new)); print("apply_strn_rt: scatn (prog:vs.core/rt-scatn) after rt-scat")

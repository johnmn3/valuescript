#!/usr/bin/env python3
"""R6 STRLEAF (race-nk, 2026-11-16) — program_runtime.vs, the strings `str` builds:
  F1 scat / scatn: the result is ONE leaf of its exact size with the pieces put straight in (put_str: one memory.copy a
     STRING_LEAF piece), at every size — the large path's shape. The small path was a staging block, a byte-by-byte copy
     through pg_string_byte_at (rpl_put: one call a byte), string_create's copy into a leaf, and the staging freed.
  F2 num_leaf: the digits counted, then written from the end straight into one leaf of their exact size; it was a 24-B
     digit scratch, a staging block, string_create's copy and two frees — three allocations for one number's text.
  leaf_new: string_create's header (the STRING_LEAF CID, the length @+16, the index word @+20 = 0) on an alloc_sized
     block, the bytes left to the caller, who writes every one (rule 12: never zeroed, every field written); past the
     largest bitmap class it is leaf_big.
MEASURED before (race-nk LOG 2026-11-16 8:20 PM ET): `(str "a" "b")` 1,421-1,592 ns, `(str i)` ~2,000 ns, a 1BRC
entry's format 15,277 ns; ~2/3 of a str call the tally's scope, ~1/3 the concat.
Usage: apply_strleaf_rt.py <program_runtime.vs>"""
import sys
p = sys.argv[1]
s = open(p).read()
if 'STRLEAF' in s:
    sys.exit('apply_strleaf_rt: already applied')
def edit(old, new):
    global s
    c = s.count(old)
    if c != 1:
        sys.exit(f'apply_strleaf_rt: expected 1 of {old[:80]!r}, found {c}')
    s = s.replace(old, new)
# leaf_new beside leaf_big
edit('''     (wasm/defn- leaf_big [len]''', '''     ;; STRLEAF (race-nk R6): a STRING_LEAF of `len` payload bytes at any size, its header written as string_create writes
     ;; it (the CID, the length @+16, the index word @+20 = 0); the caller writes every payload byte @+24
     (wasm/defn- leaf_new [len]
       (wasm/let [r 0]
         (wasm/when (wasm/>u (wasm/+ len 24) 10240) (wasm/return (leaf_big len)))
         (wasm/set! r (alloc_sized (wasm/+ len 24)))
         (wasm/i64-store r (wasm/i64-const "-7523094288207667918"))   ;; STRING_LEAF_CID_LO
         (wasm/i64-store r (wasm/i64-const "-6148914691236517206") :offset 8)   ;; STRING_LEAF_CID_HI
         (wasm/i32-store r len :offset 16)
         (wasm/i32-store r 0 :offset 20)
         r))
     (wasm/defn- leaf_big [len]''')
# F1 scat
edit('''         (wasm/when (wasm/>u (wasm/+ (wasm/+ n m) 24) 10240)
           (wasm/set! stg (leaf_big (wasm/+ n m)))
           (wasm/set! w (put_str (wasm/+ stg 24) 0 sa n))
           (wasm/drop (put_str (wasm/+ stg 24) w sb m))
           (wasm/return (leaf_seal stg)))
         (wasm/set! stg (alloc_sized (wasm/+ (wasm/+ n m) 1)))
         (wasm/set! w (rpl_put 1 stg 0 sa 0 n))
         (wasm/set! w (rpl_put 1 stg w sb 0 m))
         (wasm/set! sa (leaf_of_buf stg w))
         (free_sized stg (wasm/+ (wasm/+ n m) 1))
         sa))''', '''         ;; STRLEAF F1 (race-nk R6): one leaf of the exact size at every size, the pieces put straight in
         (wasm/set! stg (leaf_new (wasm/+ n m)))
         (wasm/set! w (put_str (wasm/+ stg 24) 0 sa n))
         (wasm/drop (put_str (wasm/+ stg 24) w sb m))
         (leaf_seal stg)))''')
# F1 scatn
edit('''         (wasm/when (wasm/>u (wasm/+ n 24) 10240)
           (wasm/set! stg (leaf_big n))''', '''         ;; STRLEAF F1 (race-nk R6): one leaf of the exact size at every size, the pieces put straight in
         (wasm/set! stg (leaf_new n))''')
edit('''           (wasm/set! w (put_str (wasm/+ stg 24) w sh lh))
           (wasm/return (leaf_seal stg)))
         (wasm/set! stg (alloc_sized (wasm/+ n 1)))
         (wasm/set! w (rpl_put 1 stg w sa 0 la))
         (wasm/set! w (rpl_put 1 stg w sb 0 lb))
         (wasm/set! w (rpl_put 1 stg w sc 0 lc))
         (wasm/set! w (rpl_put 1 stg w sd 0 ld))
         (wasm/set! w (rpl_put 1 stg w se 0 le))
         (wasm/set! w (rpl_put 1 stg w sf 0 lf))
         (wasm/set! w (rpl_put 1 stg w sg 0 lg))
         (wasm/set! w (rpl_put 1 stg w sh 0 lh))
         (wasm/set! r (leaf_of_buf stg w))
         (free_sized stg (wasm/+ n 1))
         r))''', '''           (wasm/set! w (put_str (wasm/+ stg 24) w sh lh))
           (leaf_seal stg)))''')
# F2 num_leaf
edit('''       (wasm/let [tk 0 d :- :f64 0 v :- :i64 0 neg 0 sc 0 n 0 stg 0 i 0]
         (wasm/when (wasm/<u x 65536) (wasm/return -1))''', '''       (wasm/let [tk 0 d :- :f64 0 v :- :i64 0 u :- :i64 0 neg 0 sc 0 n 0 stg 0 i 0]
         (wasm/when (wasm/<u x 65536) (wasm/return -1))''')
a = s.index('''         (wasm/set! sc (alloc_sized 24))
         (wasm/set! n 0)''')
b = s.index('''         (free_sized sc 24)
         (leaf_of_stg stg i (wasm/+ i 2))))''') + len('''         (free_sized sc 24)
         (leaf_of_stg stg i (wasm/+ i 2))))''')
if s.count('(free_sized sc 24)\n         (leaf_of_stg stg i (wasm/+ i 2))))') != 1:
    sys.exit('apply_strleaf_rt: num_leaf tail not unique')
s = s[:a] + '''         ;; STRLEAF F2 (race-nk R6): the digits counted, then written from the end into one leaf of their exact size
         (wasm/set! u v)
         (wasm/set! n 1)
         (wasm/block c0
           (wasm/loop C0
             (wasm/set! u (wasm/div-u u 10))
             (wasm/br-if c0 (wasm/zero? u))
             (wasm/set! n (wasm/+ n 1))
             (wasm/br C0)))
         (wasm/set! i (wasm/+ n neg))
         (wasm/set! stg (leaf_new i))
         (wasm/when neg (wasm/i32-store8 (wasm/+ stg 24) 45))
         (wasm/set! sc (wasm/+ (wasm/+ stg 24) i))
         (wasm/block d0
           (wasm/loop L0
             (wasm/set! sc (wasm/- sc 1))
             (wasm/i32-store8 sc (wasm/+ 48 (wasm/i32-wrap-i64 (wasm/rem-u v 10))))
             (wasm/set! v (wasm/div-u v 10))
             (wasm/br-if d0 (wasm/zero? v))
             (wasm/br L0)))
         stg))''' + s[b:]
open(p, 'w').write(s)
print('apply_strleaf_rt: applied (leaf_new; F1 scat, scatn; F2 num_leaf)')

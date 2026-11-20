#!/usr/bin/env python3
"""pair 10 KERNEL: program_runtime.vs fast paths (box 2026-11-15, John's pair-10 list items 2-3). Rides AFTER SCAN
(program_runtime.vs is a kernel port the mint check hashes whole; the driver's SCAN re-encode re-encodes it).
  2'. pstr1 (rt-str1, str's number arm): an INT32 box prints through $num_leaf at once. Before, an INT32 matched none
      of pstr1's arms (bign / xkind / dblmp|lngmp / string / text / regex / ns) and fell to $cv_prstr, the generic
      printer. MEASURED before (pair 9): (vs.core/rt-str1 7) 3.6 us; $num_leaf is a digit loop.
  3.  pcompare: the SHORT-STRING fast path — two string LEAVES (STRING_LEAF_CID_LO, so neither is a symbol marker,
      a keyword or a rope) compare their bytes in place through $bytes_cmp, before $cmp_class's predicate chain and
      $str_flat. MEASURED before: (vs.core/rt-compare "Station12=1" "Station12=2") 0.85 us; sort of 413 keys 8.9 ms.
Usage: apply_kernel10.py <program_runtime.vs>"""
import sys
p = sys.argv[1]; s = open(p, encoding='utf-8').read()
MARK = ';; PAIR10-KERNEL'
if MARK in s: sys.exit('apply_kernel10: already applied')
def sub(old, new, what):
    global s
    n = s.count(old)
    if n != 1: sys.exit(f'apply_kernel10: anchor {what!r} found {n}x (want 1) — re-base, never force')
    s = s.replace(old, new)
sub("""     (wasm/defn- pstr1 [x]
       (wasm/when (nilp x) (wasm/return (mklit 0 0 0)))""",
"""     (wasm/defn- pstr1 [x]
       (wasm/when (nilp x) (wasm/return (mklit 0 0 0)))
       ;; PAIR10-KERNEL: an INT32 box its digits at once ($num_leaf), not through $cv_prstr's generic print (3.6 us)
       (wasm/when (wasm/>u x 65535)
         (wasm/when (wasm/= (wasm/i32-load x) -791621423) (wasm/return (num_leaf x))))""", 'pstr1 head')
sub("""     (wasm/defn- pcompare [a b]
       (wasm/let [ca 0 cb 0 n 0 m 0 i 0 c 0]
         (wasm/when (wasm/= a b) (wasm/return 0))""",
"""     (wasm/defn- pcompare [a b]
       (wasm/let [ca 0 cb 0 n 0 m 0 i 0 c 0]
         (wasm/when (wasm/= a b) (wasm/return 0))
         ;; PAIR10-KERNEL short-string fast path: two string LEAVES (the leaf cid: no symbol marker, keyword or rope)
         ;; compare their bytes in place — $cmp_class's chain and $str_flat skipped
         (wasm/when (wasm/bit-and (wasm/>u a 65535) (wasm/>u b 65535))
           (wasm/when (wasm/bit-and (wasm/= (wasm/i64-load a) (wasm/i64-const "-7523094288207667918"))
                                    (wasm/= (wasm/i64-load b) (wasm/i64-const "-7523094288207667918")))
             (wasm/when (wasm/bit-and (wasm/zero? (is_sym_marker a)) (wasm/zero? (is_sym_marker b)))
               (wasm/return (bytes_cmp (wasm/+ a 24) (kernel/string_length a) (wasm/+ b 24) (kernel/string_length b))))))""", 'pcompare head')
open(p, 'w', encoding='utf-8').write(s)
print('apply_kernel10: program_runtime.vs patched: pstr1 INT32 fast path; pcompare short-string leaf fast path')

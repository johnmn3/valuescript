#!/usr/bin/env python3
# apply_psort_rt.py <program_runtime.vs> — PAIR 13 lever (box 2026-11-16): psort marked its answer builder SEQ (@+20)
# BEFORE pushing the n sorted items, and accpush on a SEQ view copies the whole data block first (acc_data_copy, whose
# publish walks every slot as an edge): n pushes, O(n^2) copies and holds. MEASURED (pair 12, box, 1w guest profile,
# mapit13.vs): (doall (sort v)) of 413 strings 6.2-8.4 ms, accpush 42.6% of the samples, the compares negligible.
# The mark is now written after the pushes (and on the empty answer): the same builder, the same items, SEQ-marked.
import sys
p = sys.argv[1]; s = open(p).read(); M = ";; PAIR13-PSORT (box 2026-11-16)"
if M in s: print("already applied"); sys.exit(0)
a = """         (wasm/set! h (accnew))
         (wasm/i32-store h 542197075 :offset 20)
         (wasm/when (wasm/zero? n) (wasm/return h))
         (wasm/set! sz (wasm/+ (wasm/shl n 2) 8))"""
b = """         (wasm/set! h (accnew))
         """ + M + """: the SEQ mark after the pushes (accpush copies a SEQ view's block)
         (wasm/when (wasm/zero? n) (wasm/i32-store h 542197075 :offset 20) (wasm/return h))
         (wasm/set! sz (wasm/+ (wasm/shl n 2) 8))"""
if s.count(a) != 1: sys.exit("psort head anchor")
s = s.replace(a, b)
a2 = """             (wasm/set! i (wasm/+ i 1))
             (wasm/br l1)))
         (free_sized items sz)
         (free_sized keys sz)
         (free_sized src sz)
         (free_sized dst sz)
         h))"""
b2 = """             (wasm/set! i (wasm/+ i 1))
             (wasm/br l1)))
         (wasm/i32-store h 542197075 :offset 20)   """ + M + """
         (free_sized items sz)
         (free_sized keys sz)
         (free_sized src sz)
         (free_sized dst sz)
         h))"""
if s.count(a2) != 1: sys.exit("psort tail anchor")
s = s.replace(a2, b2); open(p, "w").write(s); print("ok")

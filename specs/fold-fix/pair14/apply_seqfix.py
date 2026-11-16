#!/usr/bin/env python3
"""apply_seqfix.py <vs-root> — PAIR 14 (box 2026-11-16): vs-seq's HAMT arm, two passes.

MEASURED on pair 13 (probes fmtp2/fmtp4, 413-entry persistent map, medians of 7):
first/next over the chain vs-seq builds from a HAMT costs 2,149 us; the SAME entries
copied through a vector and re-seq'd traverse in 361 us; reduce over the HAMT chain
4,061 us vs 766 us for the roundtripped chain; nth on an entry is exonerated
(+0.85 ms over a 4.06 ms walk). The one-pass arm creates each [k v] entry INSIDE the
consing loop, interleaving entry and cell allocation; chains consed from pre-existing
elements (the vector arm's shape) traverse ~6x faster per step. Fix: pass 1 builds all
entries into a transient vector, pass 2 conses the chain from the finished vector —
the tb-18 arm's construction, verbatim in shape. Semantics unchanged: same entries,
same order (hmKeysArm/hmValsArm walk one order), same eager Cons chain of [k v]."""
import sys, pathlib
p = pathlib.Path(sys.argv[1]) / "src/vs/core.vs"; t = p.read_text()
MARK = ";; PAIR14-SEQFIX (box 2026-11-16)"
if MARK in t: print("apply_seqfix: already applied"); sys.exit(0)
old = """              (let [vs (__vs-hmValsArm coll)]   ;; PAIR10-CORE: values by index (hmKeysArm / hmValsArm walk one order)
                (loop [i (- (alength ks) 1)
                       acc nil]
                  (if (< i 0)
                    acc
                    (recur (- i 1)
                           (cons-cell
                             (-c2-vector2 (aget ks i) (aget vs i))
                             acc)))))))"""
if t.count(old) != 1: sys.exit(f"apply_seqfix: HAMT arm anchor found {t.count(old)}x")
new = """              (let [vs (__vs-hmValsArm coll)   ;; PAIR10-CORE: values by index (hmKeysArm / hmValsArm walk one order)
                    kn (alength ks)
                    ;; PAIR14-SEQFIX (box 2026-11-16): two passes — build every
                    ;; [k v] entry into a transient vector first, then cons the
                    ;; chain from the finished vector (the tb-18 arm's shape).
                    ;; Creating entries inside the consing loop interleaves
                    ;; entry/cell allocation and the chain traverses ~6x slower
                    ;; per step (pair-13 probes: 2,149 us vs 361 us over 413).
                    entries (persistent!
                              (loop [j 0
                                     tv (transient [])]
                                (if (= j kn)
                                  tv
                                  (recur (+ j 1)
                                         (conj! tv (-c2-vector2 (aget ks j) (aget vs j)))))))]
                (loop [i (- kn 1)
                       acc nil]
                  (if (< i 0)
                    acc
                    (recur (- i 1)
                           (cons-cell
                             (vector-nth-arm entries i)
                             acc)))))))"""
t = t.replace(old, new)
p.write_text(t); print("apply_seqfix: vs-seq HAMT arm -> two-pass (entries vector, then cons)")

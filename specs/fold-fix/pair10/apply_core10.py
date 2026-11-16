#!/usr/bin/env python3
"""pair 10 CORE: core.vs fast paths (box 2026-11-15, John's pair-10 list items 1-2).
  1. vs-first / vs-seq HAMT arms pair each key with its value BY INDEX from the hmValsArm walk (the same
     enumeration order as hmKeysArm: kernel k7keys/k7vals) instead of one -c2-get3 hash lookup per key.
     (The compiled program's (seq m) / (map f m) path is prog--seq -> rt-items ($pitems), already index-paired;
     these two arms are the legacy/interpreter path and prog--first's fallback.)
  2. str on the common arities: a TEXT argument (rt-text?: a string, not a symbol) is itself and a NUMBER is
     rt-str1 (kernel pstr1) — both skip prog-h-str1's map/uuid/tuple/struct/reduced chain (each a core call,
     ~0.45-0.9 us with its scope); str--N concatenates flat (rt-scat chain inline), not through str--(N-1).
     Semantics: prog-h-str1 answers rt-str1 for every non-map, non-tuple, non-struct, non-reduced value, and a
     number or a text is none of those; str--1 keeps its deferred-text arm (a deferred text is a struct, not text).
MEASURED before (pair 9 builder 9bbdffd5, box, 4000 calls): (str "abc") 1.5 us, (str i) 5.3 us, (str "ab" "cd")
3.2 us, (str "a" i "." 3) 13.5 us; rt-text?/rt-num? ~0.03 us.
Usage: apply_core10.py <vs-root>   (edits <vs-root>/src/vs/core.vs in place; idempotent refusal on re-run)"""
import sys, os
root = sys.argv[1]; p = os.path.join(root, 'src', 'vs', 'core.vs')
s = open(p, encoding='utf-8').read()
MARK = ';; ══ PAIR10-CORE'
if MARK in s: sys.exit('apply_core10: already applied (marker present)')
def sub(old, new, what):
    global s
    n = s.count(old)
    if n != 1: sys.exit(f'apply_core10: anchor {what!r} found {n}x (want 1) — re-base the fragment, never force')
    s = s.replace(old, new)
# 1a vs-first
sub("""                (let [ks (__vs-hmKeysArm coll)]
                  (if (nil? ks) nil (-c2-vector2 (aget ks 0) (-c2-get3 coll (aget ks 0) nil))))""",
    """                (let [ks (__vs-hmKeysArm coll)]   ;; PAIR10-CORE: the value by index from the vals walk (same order)
                  (if (nil? ks) nil (-c2-vector2 (aget ks 0) (aget (__vs-hmValsArm coll) 0))))""", 'vs-first hamt')
# 1b vs-seq
sub("""          (let [ks (__vs-hmKeysArm coll)]
            (if (nil? ks)
              nil
              (loop [i (- (alength ks) 1)
                     acc nil]
                (if (< i 0)
                  acc
                  (recur (- i 1)
                         (cons-cell
                           (-c2-vector2 (aget ks i) (-c2-get3 coll (aget ks i) nil))
                           acc))))))""",
    """          (let [ks (__vs-hmKeysArm coll)]
            (if (nil? ks)
              nil
              (let [vs (__vs-hmValsArm coll)]   ;; PAIR10-CORE: values by index (hmKeysArm / hmValsArm walk one order)
                (loop [i (- (alength ks) 1)
                       acc nil]
                  (if (< i 0)
                    acc
                    (recur (- i 1)
                           (cons-cell
                             (-c2-vector2 (aget ks i) (aget vs i))
                             acc)))))))""", 'vs-seq hamt')
# 2 str
old = """(defn prog--str--1 [a] (if (deferred-text? a) (materialise-text! a) (prog-h-str1 a)))
(defn prog--str--2 [a b] (rt-scat (prog-h-str1 a) (prog-h-str1 b)))
(defn prog--str--3 [a b c] (rt-scat (prog--str--2 a b) (prog-h-str1 c)))
(defn prog--str--4 [a b c d] (rt-scat (prog--str--3 a b c) (prog-h-str1 d)))
(defn prog--str--5 [a b c d e] (rt-scat (prog--str--4 a b c d) (prog-h-str1 e)))
(defn prog--str--6 [a b c d e f] (rt-scat (prog--str--5 a b c d e) (prog-h-str1 f)))
(defn prog--str--7 [a b c d e f g] (rt-scat (prog--str--6 a b c d e f) (prog-h-str1 g)))
(defn prog--str--8 [a b c d e f g h] (rt-scat (prog--str--7 a b c d e f g) (prog-h-str1 h)))"""
def piece(v): return f"(if (rt-text? {v}) {v} (prog-h-str1n {v}))"
def chain(vs):
    e = piece(vs[0])
    for v in vs[1:]: e = f"(rt-scat {e} {piece(v)})"
    return e
L = 'abcdefgh'
new = [MARK + ' (box 2026-11-15, specs/fold-fix/pair10/apply_core10.py): str on its common arities — a text is',
       ';; itself, a number its rt-str1, without prog-h-str1\'s chain; str--N concatenates flat. MEASURED before: (str "a" i "." 3)',
       ';; 13.5 us on the pair-9 builder 9bbdffd5.',
       '(defn prog-h-str1n [x] (if (rt-num? x) (rt-str1 x) (prog-h-str1 x)))',
       '(defn prog--str--1 [a] (if (rt-text? a) a (if (rt-num? a) (rt-str1 a) (if (deferred-text? a) (materialise-text! a) (prog-h-str1 a)))))']
for n in range(2, 9):
    vs = list(L[:n]); new.append(f"(defn prog--str--{n} [{' '.join(vs)}] {chain(vs)})")
sub(old, '\n'.join(new), 'prog--str--1..8')
open(p, 'w', encoding='utf-8').write(s)
print(f'apply_core10: core.vs patched ({p}): vs-first/vs-seq hamt by index; str--1..8 fast paths')

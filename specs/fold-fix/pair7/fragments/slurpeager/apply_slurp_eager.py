#!/usr/bin/env python3
"""SLURPEAGER: the SLURP splice's slurp branch answers TEXT, never a lazy FileRange-backed deferred text.

Re-derived on the box 2026-11-15 (pair 7a c287ac62): SLURP routes (slurp f) to core's W7 arm (prog--slurp--1), which
answers a DEFERRED text; split-lines over it answers a FileRange whose first/count/reduce hooks each call
fr-materialise-lines (a whole-file read + split PER CALL), and the kernel's own count / seq do not know the shape:
vanilla_main 25192 ns/row vs 8634 for the same program over (str (slurp f)) (same pair, same file, hash 0dbaefdd),
5M rows -> slab OOM 'building a map'; (count (str/split-lines (slurp f))) throws 'count not supported on this type:
FileRange'; edge_probe 'Don't know how to create ISeq from: object' (pair 6K: 64/64 on the same fixtures).
Fix (analyzer.vs java-io-form, rides AFTER apply_slurp_fix.py [--literal]): the string branch becomes
  (let [java-io-t__ (vs.core/prog--slurp--1 java-io-f__)]
    (if (vs.core/deferred-text? java-io-t__) (vs.core/materialise-text! java-io-t__) java-io-t__))
i.e. core's stamped open + ONE stamp-checked read through the text's cell (materialise-text!: cached, read once),
answered as a flat string, so split-lines answers lines and the fold never sees an uncached lazy range. The W7 regular-
file / fallback discipline of prog--slurp--1 is kept (non-regular files fall through inside it as before).
Usage: apply_slurp_eager.py <vs-dir> [--reverse]. Idempotent; anchor-checked; prints analyzer sha before/after.
"""
import sys, hashlib, pathlib
OLD = '(make-list (if (= nm "slurp") (accumulator-2 defer f) (accumulator-3 head f c)))'
NEW = ('(if (= nm "slurp") (make-list (accumulator-3 (reader-symbol "let") (make-vector (accumulator-2 (reader-symbol "java-io-t__") (make-list (accumulator-2 defer f)))) '
       '(make-list (accumulator-4 (reader-symbol "if") (make-list (accumulator-2 (vs.reader-host/sym "deferred-text?" "vs.core") (reader-symbol "java-io-t__"))) '
       '(make-list (accumulator-2 (vs.reader-host/sym "materialise-text!" "vs.core") (reader-symbol "java-io-t__"))) (reader-symbol "java-io-t__"))))) '
       '(make-list (accumulator-3 head f c)))')
MARK = ";; SLURPEAGER (2026-11-15): slurp answers text (materialise-text! of the deferred text), never a lazy FileRange.\n"
ANCHOR = "(defn java-io-form [head form]"
def main():
    vs = pathlib.Path(sys.argv[1]); rev = "--reverse" in sys.argv
    p = vs / "src/vs/analyzer.vs"; t = p.read_text(); b = hashlib.sha256(t.encode()).hexdigest()[:16]
    if not rev:
        if NEW in t: print(f"src/vs/analyzer.vs: {b} (already applied)"); return
        assert t.count(OLD) == 1, "SLURP splice not present (apply_slurp_fix.py first) or anchor ambiguous"
        assert t.count(ANCHOR) == 1, "java-io-form anchor"
        t = t.replace(OLD, NEW).replace(ANCHOR, MARK + ANCHOR)
    else:
        if NEW not in t: print(f"src/vs/analyzer.vs: {b} (not applied)"); return
        t = t.replace(NEW, OLD).replace(MARK, "")
    p.write_text(t); a = hashlib.sha256(t.encode()).hexdigest()[:16]
    print(f"src/vs/analyzer.vs: {b} -> {a} ({'reversed' if rev else 'SLURPEAGER applied'})")
main()

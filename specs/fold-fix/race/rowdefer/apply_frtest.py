#!/usr/bin/env python3
"""apply_frtest.py <vs-root> — file_range_test.vs under ROW v2 + DEFER (the race lane, 2026-11-15).

The W7 rows asked the MECHANISM (a deferred text, its file-range, the fold's stamped slice brackets) through a
program's (slurp p). Under DEFER a program's slurp answers a string everywhere but in a proven top-level text def, so
the mechanism rows ask core's deferred entry itself — vs.core/prog--slurp--1, the form the compiler lowers that def's
slurp to — and keep every assertion they made; new rows pin the language's side: slurp answers a string, split-lines a
vector, and a deferred def read by a later form is read as its value. Idempotent; anchors counted.
"""
import hashlib, os, sys
root = sys.argv[1]
p = os.path.join(root, "test/vs/file_range_test.vs")
s0 = open(p).read(); s = s0
def sha(b): return hashlib.sha256(b).hexdigest()[:16]
def rep(old, new, what):
    global s
    if s.count(new) == 1 and s.count(old) == 0: return
    if s.count(old) != 1: sys.exit(f"ANCHOR {what}: {s.count(old)} occurrences (want 1)")
    s = s.replace(old, new)
rep("""   (let [lines (str/split-lines (slurp p))]
     (if (nil? w)""", """   ;; the file-range of p, through core's deferred entry (DEFER: a program's own slurp answers a string)
   (let [lines (str/split-lines (vs.core/prog--slurp--1 p))]
     (if (nil? w)""", "range-fold source")
rep("""    (is (true? (vs.core/deferred-text? (slurp p))))
    (is (false? (string? (slurp p))))
    (is (true? (vs.core/file-range? (str/split-lines (slurp p)))))
""", """    ;; the mechanism, asked of core's deferred entry
    (is (true? (vs.core/deferred-text? (vs.core/prog--slurp--1 p))))
    (is (false? (string? (vs.core/prog--slurp--1 p))))
    (is (true? (vs.core/file-range? (str/split-lines (vs.core/prog--slurp--1 p)))))
    ;; the language: a program's slurp answers a string, its split-lines a vector
    (is (true? (string? (slurp p))))
    (is (= "alpha\\nbeta\\ngamma\\n" (slurp p)))
    (is (true? (vector? (str/split-lines (slurp p)))))
    (is (= ["alpha" "beta" "gamma"] (vec (str/split-lines (slurp p)))))
""", "w7-1 rows")
tail = """
;; DEFER (the race lane, 2026-11-15): a top-level text def and its lines def are deferred by the compiler; a later
;; form that reads them reads the string and the vector they stand for
(spit "file_range_defer.txt" "x;1.0\\ny;2.0\\n")
(def w7-d-text (slurp "file_range_defer.txt"))
(def w7-d-lines (str/split-lines w7-d-text))
(deftest w7-14-deferred-defs-read-as-values
  (is (true? (string? w7-d-text)))
  (is (= "x;1.0\\ny;2.0\\n" w7-d-text))
  (is (true? (vector? w7-d-lines)))
  (is (= ["x;1.0" "y;2.0"] w7-d-lines))
  (is (= 12 (count w7-d-text)))
  (is (= "x;1.0" (first w7-d-lines)))
  (rm "file_range_defer.txt"))
"""
if "w7-14-deferred-defs-read-as-values" not in s:
    s = s.rstrip("\n") + "\n" + tail
if s != s0: open(p, "w").write(s)
print(f"test/vs/file_range_test.vs: {sha(s0.encode())} -> {sha(s.encode())} ({'changed' if s != s0 else 'same'})")

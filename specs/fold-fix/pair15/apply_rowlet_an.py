#!/usr/bin/env python3
"""apply_rowlet_an.py <vs-root> — RACE-NK R3 (box 2026-11-16): the ROW site binds its generic helpers as LOCALS of the
site's def instead of interning each one as a var.

MEASURED (R2 pair, v500k, 4 workers, probe p8a/p8b, 7 interleaved runs, same output hash): the 15 helper defs + __row-db
inside the fold window cost min 18 / median 18 ms of fold; bound by one let, min 12 / median 16. A def interns its var
through the namespace db (d1 probe: ~130-240 us a def, 76 % of it the ns-db swap). The 5M-row scan is no slower bound
(1w 154-162 vs 162-178 ms; 4w 57-75 vs 52-80). __row-pool stays a var: the window pool a re-evaluated site reuses."""
import sys, pathlib
p = pathlib.Path(sys.argv[1]) / "src/vs/analyzer.vs"; t = p.read_text()
MARK = ";; RACE-NK-R3"
if MARK in t: print("apply_rowlet_an: already applied"); sys.exit(0)
if "RACE-NK-R2" not in t: sys.exit("apply_rowlet_an: analyzer is not R2's")
def sub(old, new):
    global t
    if t.count(old) != 1: sys.exit(f"apply_rowlet_an: anchor found {t.count(old)}x: {old[:70]!r}")
    t = t.replace(old, new)
sub("""(defn rd-helper-forms []
  (vs.reader/read-string-all (rd-helper-text) nil))
""", """(defn rd-helper-forms []
  (vs.reader/read-string-all (rd-helper-text) nil))

;; RACE-NK-R3 (box 2026-11-16): the helpers are bound as LOCALS of the site's def, not interned as vars — a def interns
;; through the namespace db (MEASURED, R2 v500k 4w: 16 helper defs inside the fold window, min fold 18 ms; bound by one
;; let, 12 ms). The helper text is in dependency order and no helper calls itself by name (each loops by recur), so
;; one sequential let binds them all. __row-pool stays a var: the window pool a re-evaluated site reuses.
(defn rd-helper-kept? [h] (= (reader-symbol-name (form-nth h 1)) "__row-pool"))
(defn rd-helper-let [hs body]
  (let [n (form-count hs)
        bs (loop [i 0 a (reader-accum-new)]
             (if (< i n)
               (let [h (form-nth hs i)]
                 (if (rd-helper-kept? h)
                   (recur (+ i 1) a)
                   (let [v (if (= (reader-symbol-name (form-nth h 0)) "defn")
                             (make-list (loop [j 2 b (reader-accum-push (reader-accum-new) (f6-direct-sym "fn"))]
                                          (if (< j (form-count h)) (recur (+ j 1) (reader-accum-push b (form-nth h j))) b)))
                             (form-nth h 2))]
                     (recur (+ i 1) (reader-accum-push (reader-accum-push a (form-nth h 1)) v)))))
               a))]
    (f6-direct-l3 (f6-direct-sym "let") (make-vector bs) body)))
""")
sub(""";; the rewritten root form for a planned site: (do <capture defs> <helper defns> (def S <the guarded fast path>))
""", """;; the rewritten root form for a planned site: (do <capture defs> (def __row-pool ..) (def S (let [<the helpers as
;; locals, RACE-NK-R3>] <the guarded fast path>)))
""")
sub("""        all (loop [i 0 a caps] (if (< i nh) (recur (+ i 1) (reader-accum-push a (form-nth hs i))) a))]
    (rd-trace! (str "site: " (reader-symbol-name (form-nth form 1)) " takes the streamed row fold over " lnm " (per-row, " nh " helper forms)"))
    (make-list (reader-accum-push all (make-list (accumulator-3 (form-nth form 0) (form-nth form 1) newinit))))))""",
"""        all (loop [i 0 a caps] (if (< i nh) (recur (+ i 1) (if (rd-helper-kept? (form-nth hs i)) (reader-accum-push a (form-nth hs i)) a)) a))]
    (rd-trace! (str "site: " (reader-symbol-name (form-nth form 1)) " takes the streamed row fold over " lnm " (per-row, " nh " helper forms, bound as locals)"))
    (make-list (reader-accum-push all (make-list (accumulator-3 (form-nth form 0) (form-nth form 1) (rd-helper-let hs newinit)))))))""")
p.write_text(t); print("apply_rowlet_an: ROW helpers bound as locals of the site's def (__row-pool kept a var)")

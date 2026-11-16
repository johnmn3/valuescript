#!/usr/bin/env python3
"""apply_eagermap_an.py <vs-root> — RACE-NK R4 EAGERMAP (box 2026-11-16): at a program's root form, a lazy (map f c)
written as the collection argument of a consumer that realizes every item, in order, before any other user code
runs — sort (1–2 args), sort-by (2–3), vec, set, clojure.string/join (1–2) — reads as (mapv f c).

MEASURED (R3 pair): a lazy map costs ~24 µs an item ((doall (map f s)) 407 items ~10 ms; (mapv f m) 1.6 ms); vanilla's
format, `(sort (map ent-str stats))`, v500k 1w, 7 interleaved runs: 24–33 ms (median 25) as written, 12–14 (median 13)
with mapv written by hand, the same output hash. Observables (probe semp.vs, R3): every consumer answers the same value,
seq?/vector?/type (sort and sort-by an ArraySeq, () when empty), meta. Not rewritten: reduce and every consumer that
interleaves user code with the walk or may stop early. Conservative scope: the heads resolve through f1-qname (this
namespace's defs, refers, aliases, the core roster); never inside quote / case / comment / ns / var / defmacro or a
macro outside clojure.core; the whole root form is left as written when a symbol named map, mapv, sort, sort-by, vec,
set or join stands anywhere but a call head, or a map or set literal or a letfn is in it."""
import sys, pathlib
p = pathlib.Path(sys.argv[1]) / "src/vs/analyzer.vs"; t = p.read_text()
MARK = ";; RACE-NK-R4 EAGERMAP"
if MARK in t: print("apply_eagermap_an: already applied"); sys.exit(0)
def sub(old, new):
    global t
    if t.count(old) != 1: sys.exit(f"apply_eagermap_an: anchor found {t.count(old)}x: {old[:70]!r}")
    t = t.replace(old, new)
sub(""";; THE HOOK'S REWRITE: the root form as it is analyzed, nil when it stands as written and is no aware reader.
""", """;; RACE-NK-R4 EAGERMAP (box 2026-11-16; race-nk/r4/apply_eagermap_an.py): a lazy (map f c) written as the collection
;; argument of a consumer that realizes every item, in order, before any other user code runs — sort, sort-by, vec, set,
;; clojure.string/join — reads as (mapv f c): the same f calls in the same order, the same first throw, the consumer's
;; own answer. MEASURED (R3): a lazy map item ~24 µs, a mapv item ~4; vanilla's format 25 → 13 ms (median, v500k 1w).
;; rd-em-consumer: the index of the collection argument of a whole-realizing consumer call, -1 otherwise
(defn rd-em-consumer [x ns]
  (if (if (form-list? x) (if (> (form-count x) 1) (reader-symbol? (form-nth x 0)) false) false)
    (let [q (f1-qname (form-nth x 0) ns)
          n (form-count x)]
      (cond (nil? q) -1
            (= q "clojure.core/sort") (if (< n 4) (- n 1) -1)
            (= q "clojure.core/sort-by") (if (if (> n 2) (< n 5) false) (- n 1) -1)
            (= q "clojure.core/vec") (if (= n 2) 1 -1)
            (= q "clojure.core/set") (if (= n 2) 1 -1)
            (= q "clojure.string/join") (if (< n 4) (- n 1) -1)
            :else -1))
    -1))
;; (map f c) — one collection, the core's map
(defn rd-em-map? [x ns]
  (if (if (form-list? x) (= (form-count x) 3) false)
    (if (reader-symbol? (form-nth x 0)) (= (f1-qname (form-nth x 0) ns) "clojure.core/map") false)
    false))
;; a list whose arguments are data or another macro's: never walked
(defn rd-em-opaque? [x ns]
  (let [h (form-nth x 0)]
    (if (reader-symbol? h)
      (let [nm (reader-symbol-name h)]
        (if (or (= nm "quote") (= nm "case") (= nm "comment") (= nm "ns") (= nm "var") (= nm "defmacro"))
          true
          (let [q (f1-qname h ns)]
            (if (nil? q)
              false
              (if (string-starts-with? q "clojure.core/") false (not (nil? (mx-macro-for-head h ns))))))))
      false)))
(defn rd-em-has? [x ns]
  (cond
    (form-list? x)
    (if (= (form-count x) 0)
      false
      (if (rd-em-opaque? x ns)
        false
        (let [k (rd-em-consumer x ns)]
          (if (if (< 0 k) (rd-em-map? (form-nth x k) ns) false)
            true
            (loop [i 0]
              (if (< i (form-count x)) (if (rd-em-has? (form-nth x i) ns) true (recur (+ i 1))) false))))))
    (form-vector? x)
    (loop [i 0]
      (if (< i (form-count x)) (if (rd-em-has? (form-nth x i) ns) true (recur (+ i 1))) false))
    :else false))
;; a name the rewrite reads standing anywhere but a call head, a map or set literal, or a letfn: the form is left as written
(defn rd-em-shadow? [x]
  (cond
    (form-list? x)
    (loop [i 0]
      (if (< i (form-count x))
        (let [e (form-nth x i)]
          (if (= i 0)
            (if (reader-symbol? e)
              (if (= (reader-symbol-name e) "letfn") true (recur (+ i 1)))
              (if (rd-em-shadow? e) true (recur (+ i 1))))
            (if (rd-em-shadow? e) true (recur (+ i 1)))))
        false))
    (form-vector? x)
    (loop [i 0]
      (if (< i (form-count x)) (if (rd-em-shadow? (form-nth x i)) true (recur (+ i 1))) false))
    (reader-symbol? x)
    (let [nm (reader-symbol-name x)]
      (or (= nm "map") (= nm "mapv") (= nm "sort") (= nm "sort-by") (= nm "vec") (= nm "set") (= nm "join")))
    (form-map? x) true
    (form-set? x) true
    :else false))
;; the walk: lists and vectors on the way to a site rebuilt, every other form the same object
(defn rd-em-walk [x ns]
  (if (rd-em-has? x ns)
    (let [n (form-count x)
          k (if (form-list? x) (rd-em-consumer x ns) -1)
          a (loop [i 0 a (reader-accum-new)]
              (if (< i n)
                (let [e (form-nth x i)
                      e2 (if (if (= i k) (rd-em-map? e ns) false)
                           (f6-direct-l3 (f6-direct-sym "mapv") (rd-em-walk (form-nth e 1) ns) (rd-em-walk (form-nth e 2) ns))
                           (rd-em-walk e ns))]
                  (recur (+ i 1) (reader-accum-push a e2)))
                a))]
      (if (form-list? x) (make-list a) (make-vector a)))
    x))
;; the root form with every site rewritten, nil when it has none (or the scope rule leaves it as written)
(defn rd-eager-root [form ns]
  (if (if (form-list? form) (rd-em-has? form ns) false)
    (if (rd-em-shadow? form)
      nil
      (if (= (f1-qname (f6-direct-sym "mapv") ns) "clojure.core/mapv")
        (do (rd-trace! "EAGERMAP: a whole-realizing consumer's lazy map reads as mapv")
            (rd-em-walk form ns))
        nil))
    nil))

;; THE HOOK'S REWRITE: the root form as it is analyzed, nil when it stands as written and is no aware reader.
""")
sub("""               (rd-text-def? form scope ns) (rd-text-rewrite form ns)
               :else nil)]""", """               (rd-text-def? form scope ns) (rd-text-rewrite form ns)
               :else (rd-eager-root form ns))]""")
p.write_text(t); print("apply_eagermap_an: EAGERMAP at the root-form hook")

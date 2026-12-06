;; lever T2 — a scope that holds nothing costs nothing (docs/perf-research/GEOMEAN-LEVERS.md §4.1 T2; §6 "(rem i 1000)
;; costs a scope, not a divide"; probe valuescript@ebbdac9e7:bench/perfc/rem_gates.clj). Commit: b263fd4a08e, its two T2 hunks:
;;   jit_wasm.vs   w5-sc-div-const-call?: rem / quot / mod (rung ops 62-64) of two longs whose divisor is an i32 literal
;;                 other than 0 and -1 is a numeric call for the scope-purity proof (w5-sc-numeric-call?) — it can
;;                 neither throw nor trap, allocates and holds nothing. Before, `(+ acc (rem i 1000))` opened and closed
;;                 a scope every iteration. A variable divisor keeps its scope.
;;   tally.vs      THE EMPTY CLOSE: a value below HEADER_SIZE (nil, a raw scalar) closing a scope that never
;;                 materialized, with no read mark (RMASK) and no floor (FLR), is the depth write, answered before the
;;                 mode load, tl_desc and the tally_scope_toss call. Reaches every scope that still opens and builds
;;                 nothing — whatever the emitter could not prove pure.
;; Scoreboard rows (prim_rows.clj, verbatim): aget-long (61 % scope legs; its aget scope is opened MARKING, so the kernel
;; arm does not take its close — §4.1's caution; it moves only as far as the rem proof removes ITS scope), aset-long
;; (74.5 %: the rem's scope and the aset's), kw-eq (34 %: a close of nothing — the kernel arm), lazy-map-reduce (84 %:
;; its fold runs through closures no proof covers — the kernel arm). Expected: faster; aget-long and aset-long the least
;; certain (§6: each of their three scope causes costs the whole 8.6-8.8 ns alone).
;; Micro rows (rem_gates.clj's shapes):
;;   t2-rem-loop     (+ acc (rem i 1000)) — rem-const: 9.03 ns native before, against 0.43 for bit-and; the proof now
;;                   admits the rem, so the iteration opens no scope. Expected: much faster (toward t2-bitand-loop).
;;   t2-quot-loop    (+ acc (quot i 1000)) — quot-const (7.92 ns before), op 63 of the same arm. Expected: much faster.
;;   t2-bitand-loop  (+ acc (bit-and i 1023)) — and-const: never opened a scope; the control. Expected: flat.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/t2.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/t2.clj -e '(perfc.lever-t2/-main "100000")'
(ns perfc.lever-t2)

(defn f1 [x] (+ x 3))
(defn aget-long [n ^longs a] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (aget a (rem i 1000)))) acc)))
(defn aset-long [n ^longs a] (loop [i 0] (if (< i n) (do (aset a (rem i 1000) i) (recur (inc i))) (aget a 999))))
(defn lazy-map-reduce [n] (reduce + 0 (map f1 (range n))))
(defn kw-eq [n k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= k :a) (inc acc) acc)) acc)))

(defn t2-rem-loop [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (rem i 1000))) acc)))
(defn t2-quot-loop [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (quot i 1000))) acc)))
(defn t2-bitand-loop [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (bit-and i 1023))) acc)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row* [tag nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println tag nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn row [nm n g] (row* "ROW" nm n g))

(defn -main [& args]
  (let [n (parse-long (first args))   ;; NOT Long/parseLong (prim_rows.clj)
        a (long-array 1000)
        ka (keyword (str "a"))]       ;; kw-eq's keyword, made at run time: :a
    (row "aget-long" n #(aget-long n a))
    (row "aset-long" n #(aset-long n a))
    (row "kw-eq" n #(kw-eq n ka))
    (row "lazy-map-reduce" n #(lazy-map-reduce n))
    (row "t2-rem-loop" n #(t2-rem-loop n))
    (row "t2-quot-loop" n #(t2-quot-loop n))
    (row "t2-bitand-loop" n #(t2-bitand-loop n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))

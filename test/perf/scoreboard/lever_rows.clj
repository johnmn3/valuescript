;; lever_rows — the lever batch's own rows (validation, 2026-12-03): one row per lever whose path no scoreboard row
;; isolates, plus T1's target rows (run once plain and once under VS_T1=1 on the same pair, a fresh cache each: the flag
;; is read when the program is compiled). Same shape as prim_rows.clj: a tight loop of n operations per row, the median
;; and minimum of 5 timed runs after 5 warm-ups as ns an operation, and its answer (both sides must agree).
;; The levers the scoreboard's own rows already isolate are measured there (docs/perf-research/impl/VALIDATION.md maps
;; each lever to its row). Run through the scoreboard so every number has a JVM beside it:
;;   vs-aot --host --inherit-env --dir /::/ scoreboard.wasm --root <tree> --prog <abs>/test/perf/scoreboard/lever_rows.clj \
;;          --ns perfc.lever-rows [--engine native] [--cache <fresh dir>]
(ns perfc.lever-rows)

(defn f1 [x] (+ x 3))
(defn call2 [f a b] (f a b))
(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(defrecord R [a b])

;; T5 front door (eqv_m): `=` of two small integers that differ — neither side a literal (so T5 (3) does not take it)
;; and neither typed by the rung, so the test goes through values-equal; k is never an element of v
(defn t5-front [n v k] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (= (nth v (rem i 1000)) k) (inc acc) acc)) acc)))
;; T5 (3): `=` of a boxed LOCAL and a small integer literal in test position (w5-eqk-box-test?)
(defn t5-eqk [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [x (nth v (rem i 1000))] (if (= x 7) (inc acc) acc))) acc)))
;; T5 (3) isolated: sixteen tests of one boxed local (a value read from a vector: an INT32 box) per iteration, so the
;; compares and not the loop's scope are the row (n operations = n/16 iterations; ns a compare)
(defn t5-eq16 [n v] (loop [i 0 acc 0]
  (if (< i (quot n 16))
    (recur (inc i) (let [x (nth v (rem i 1000)) a acc
                      a (if (= x 1) (inc a) a)
                      a (if (= x 2) (inc a) a)
                      a (if (= x 3) (inc a) a)
                      a (if (= x 4) (inc a) a)
                      a (if (= x 5) (inc a) a)
                      a (if (= x 6) (inc a) a)
                      a (if (= x 7) (inc a) a)
                      a (if (= x 8) (inc a) a)
                      a (if (= x 9) (inc a) a)
                      a (if (= x 10) (inc a) a)
                      a (if (= x 11) (inc a) a)
                      a (if (= x 12) (inc a) a)
                      a (if (= x 13) (inc a) a)
                      a (if (= x 14) (inc a) a)
                      a (if (= x 15) (inc a) a)
                      a (if (= x 16) (inc a) a)] a))
    acc)))
(defn t5-ne16 [n v] (loop [i 0 acc 0]
  (if (< i (quot n 16))
    (recur (inc i) (let [x (nth v (rem i 1000)) a acc
                      a (if (not= x 1) (inc a) a)
                      a (if (not= x 2) (inc a) a)
                      a (if (not= x 3) (inc a) a)
                      a (if (not= x 4) (inc a) a)
                      a (if (not= x 5) (inc a) a)
                      a (if (not= x 6) (inc a) a)
                      a (if (not= x 7) (inc a) a)
                      a (if (not= x 8) (inc a) a)
                      a (if (not= x 9) (inc a) a)
                      a (if (not= x 10) (inc a) a)
                      a (if (not= x 11) (inc a) a)
                      a (if (not= x 12) (inc a) a)
                      a (if (not= x 13) (inc a) a)
                      a (if (not= x 14) (inc a) a)
                      a (if (not= x 15) (inc a) a)
                      a (if (not= x 16) (inc a) a)] a))
    acc)))
;; T8 memo: a core fn read as a VALUE outside any loop (the read is in use-max's body, which the loop calls)
(defn use-max [i] (call2 max i 3))
(defn t8-memo [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (use-max i))) acc)))
;; T8 hoist: the same read inside the loop's body (h8-loop-site reads it once at loop entry)
(defn t8-hoist [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (call2 max i 3))) acc)))
;; (reduce F I (map M V)) over a vector, V of 1000 — n operations = n/1000 passes. M pure (f1): F6's C9 takes it ahead of
;; P6 (F `+`), so this row is C9's, a control
(defn reduce-map [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce + acc (map f1 v))) acc)))
;; P6's own shape since 2026-12-03 (analyzer.vs rm-site: M no pure step, any F): M a local — F core's max, and F a fn
;; literal (n operations = n/1000 passes); as written, both are core's reduce over map's lazy seq
(defn p6-max-local [n v m] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (+ acc (reduce max 0 (map m v)))) acc)))
(defn p6-lam-local [n v m] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (reduce (fn [a x] (bit-and (+ a x) 1023)) acc (map m v))) acc)))
;; kw-hash-memo: a keyword get on a 16-key map (a hash map, so the get probes by the keyword's hash)
(defn kw-lookup-big [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:k7 m))) acc)))
;; T1's target rows (GEOMEAN-LEVERS §4.1 T1): an accumulator fed by a call of unknown result kind
(defn vec-nth [n v] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v (rem i 1000)))) acc)))
(defn map-get-int [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m (rem i 1000)))) acc)))
(defn kw-lookup [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:b m))) acc)))
(defn record-field [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (:a r))) acc)))
(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
;; the same reads with the accumulator kept below 1024 (bit-and), so no row pays a Long box an operation: an accumulator
;; past 65,535 is a fresh box each `+` — MEASURED (2026-12-03, pair 08eb915035051988, native): (+ a (nth v (rem i 1000)))
;; 597 ns an operation, its bit-and twin 122 — and that box hid the lookup levers (kw-lookup-big -3 % against main)
(defn kw-lookup-small [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (:k7 m)) 1023)) acc)))
(defn map-get-int-small [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (get m (rem i 1000))) 1023)) acc)))
(defn protocol-small [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (pm t i)) 1023)) acc))))
(defn record-field-small [n r] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (bit-and (+ acc (:a r)) 1023)) acc)))

(defn med [v] (nth (sort v) (quot (count v) 2)))

(defn row [nm n g]
  (loop [i 0] (if (< i 5) (do (g) (recur (inc i))) nil))
  (let [ts (loop [i 0 acc []]
             (if (< i 5)
               (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0))))
               acc))
        r (g)]
    (println "ROW" nm (pr-str r) "med" (/ (double (med ts)) n) "min" (/ (double (apply min ts)) n))))

(defn -main [& args]
  (let [n (parse-long (first args))
        v (vec (range 1000))
        m (zipmap (range 1000) (range 1000))
        m3 (zipmap [:a :b :c] (map inc (range 3)))
        m16 (zipmap (map (fn [i] (keyword (str "k" i))) (range 16)) (range 16))
        k (+ 1000 (rem n 7))                         ;; t5-front's key, made at run time, never in v
        rr (R. (+ 5 (rem n 7)) 2)]
    (row "t5-front" n #(t5-front n v k))
    (row "t5-eqk" n #(t5-eqk n v))
    (row "t5-eq16" n #(t5-eq16 n v))
    (row "t5-ne16" n #(t5-ne16 n v))
    (row "t8-memo" n #(t8-memo n))
    (row "t8-hoist" n #(t8-hoist n))
    (row "reduce-map" n #(reduce-map n v))
    (row "p6-max-local" n #(p6-max-local n v f1))
    (row "p6-lam-local" n #(p6-lam-local n v f1))
    (row "kw-lookup-big" n #(kw-lookup-big n m16))
    (row "t1-vec-nth" n #(vec-nth n v))
    (row "t1-map-get-int" n #(map-get-int n m))
    (row "t1-kw-lookup" n #(kw-lookup n m3))
    (row "t1-record-field" n #(record-field n rr))
    (row "t1-protocol-mono" n #(protocol-mono n))
    (row "kw-lookup-small" n #(kw-lookup-small n m16))
    (row "map-get-int-small" n #(map-get-int-small n m))
    (row "protocol-small" n #(protocol-small n))
    (row "record-field-small" n #(record-field-small n rr))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))

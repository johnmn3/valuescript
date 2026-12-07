;; lever T9 — the guarded row wrappers (docs/perf-research/GEOMEAN-LEVERS.md §4.1 T9: "byte-at-a-time reads, one guard
;; per byte"). Commit: 501733055fe (kernel program_runtime, guarded-byte-direct). What it changes: pg_string_byte_at
;; answers a resident STRING_LEAF at an in-range index by ONE load while no page tier (PAGE_TABLE_ROOT_OFF) and no policy
;; (PR_TIER_POLICY_OFF) is installed — before, every byte took pm_enter (an atomic load + pm_tick), a try-table and
;; pm_leave. 193 kernel call sites read strings byte by byte through it; a row moves only by how many of those it runs.
;; Scoreboard row (prim_rows.clj, verbatim): atom-swap — rt-known-swap-fn? (f_ksw) packs the swap fn's name, for `+`
;; "vs.core/num-add" (15 bytes), into words through ksw_word, one pg_string_byte_at a byte: 15 guarded reads a swap!.
;; Expected: faster.
;; Micro rows:
;;   t9-parse-double  parse-double of a short decimal string (kernel f869, prog:parse-double): its whitespace scan and
;;                    every digit are pg_string_byte_at calls, and parse-double does no leaf_addr shortcut (parse-long
;;                    does, so it is NOT used here). Expected: faster.
;;   t9-swap-fnlit    (swap! a (fn [x] (+ x 1))): an anonymous fn has no name leaf, so f_ksw returns before ksw_word —
;;                    the same swap! machinery with no byte read. The control for atom-swap: expected flat.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/t9.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/t9.clj -e '(perfc.lever-t9/-main "100000")'
(ns perfc.lever-t9)

(defn atom-swap [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))

(defn t9-parse-double [n sv] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (> (parse-double (nth sv (rem i 1000))) 500.0) (inc acc) acc)) acc)))
(defn t9-swap-fnlit [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a (fn [x] (+ x 1))) (recur (inc i))) @a))))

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
        sv (vec (map (fn [i] (str i ".25")) (range 1000)))]   ;; t9-parse-double's strings, built at run time: "0.25" ..
    (row "atom-swap" n #(atom-swap n))
    (row "t9-parse-double" n #(t9-parse-double n sv))
    (row "t9-swap-fnlit" n #(t9-swap-fnlit n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))

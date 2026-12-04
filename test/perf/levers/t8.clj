;; lever T8 — a def's value read once per loop (docs/perf-research/GEOMEAN-LEVERS.md §4.1 T8; gate fnval-read §6).
;; Commits:
;;   d851b43028d  kernel program_runtime + vars — a clojure.core fn read as a VALUE answers from the fn-value memo while
;;                its registry miss stands (var_or_fnval records the registry generation its miss was decided under;
;;                f1024 prog:lookup-value then skips three key-minting registry lookups a read).
;;   5514506c1a7  analyzer (branch coord/lever-emit) — h8-loop-site: a clojure.core fn read as a value (never a call head)
;;                in a loop body is read once at loop entry, the loop wrapped in (let [<name>__h8 <name> ...] <loop>).
;;                Test test/vs/t8_hoist_test.vs (swap-sum: (swap! a + i) in a loop; nested: (reduce + b [j])).
;; Scoreboard rows (prim_rows.clj, verbatim): atom-swap — `+` read by name every iteration (§4.1 T8: 9 %; the test's
;; swap-sum is this row's exact shape): expected faster. protocol-mono / protocol-bi — §4.1 lists prog:lookup-value at
;; 14 % / 13 %, but that read is the protocol's METHOD TABLE var, a user def: neither commit reaches it (the hoist takes
;; core fns only; the memo answers a core fn's registry miss). Kept as controls: expected flat.
;; Micro rows:
;;   t8-fnval-read  (identical? + nil) per iteration — h_gates2.clj's fnval-read: a core fn read as a value with nothing
;;                  called (431 ns a read). The hoist makes the read once a call; the memo makes each read cheap.
;;                  Expected: much faster.
;;   t8-fnval-pass  (t8-app2 + i 1) — a core fn passed as a value to a user fn each iteration: the read the hoist lifts,
;;                  with one ordinary call left. Expected: faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/t8.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/t8.clj -e '(perfc.lever-t8/-main "100000")'
(ns perfc.lever-t8)

(defprotocol P (pm [this x]))
(deftype T1 [k] P (pm [_ x] (+ x k)))
(deftype T2 [k] P (pm [_ x] (- x k)))

(defn protocol-mono [n] (let [t (T1. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm t i))) acc))))
(defn protocol-bi [n] (let [a (T1. 3) b (T2. 3)] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (pm (if (even? i) a b) i))) acc))))
(defn atom-swap [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))

(defn t8-app2 [f a b] (f a b))
(defn t8-fnval-read [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (identical? + nil) acc (inc acc))) acc)))
(defn t8-fnval-pass [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (t8-app2 + (rem i 7) 1))) acc)))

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
  (let [n (parse-long (first args))]   ;; NOT Long/parseLong (prim_rows.clj)
    (row "atom-swap" n #(atom-swap n))
    (row "protocol-mono" n #(protocol-mono n))
    (row "protocol-bi" n #(protocol-bi n))
    (row "t8-fnval-read" n #(t8-fnval-read n))
    (row "t8-fnval-pass" n #(t8-fnval-pass n))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))

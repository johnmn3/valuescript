;; lever P8 — atoms (docs/perf-research/GEOMEAN-LEVERS.md §4.2 P8, §4.3; gates atom-swap-fn §6). Commits:
;;   b263fd4a08e  kernel program_runtime f_ksw (rt-known-swap-fn?) — the swap fn's name read ONCE into words (ksw_word)
;;                and compared, not seven guarded byte-by-byte passes (ksw_is16) for a vs.core/num-* name: 29 % of
;;                atom-swap. Every swap! of a NAMED fn pays it; a fn literal returns before the name is read.
;;   864d8ba08a5  kernel program_runtime + core.vs — swap-known-arith-entry: rt-swap-add2 answers (swap! a + x) in one
;;                kernel row when f is named + / vs.core/num-add and BOTH operands are raw or INT32 (n_arith's sum,
;;                which cannot throw); anything else answers nil and rt-try2 applies f as before.
;;   1613b23146b  kernel program_runtime + core.vs — prog-h-state-own? classifies the swap fn's name in one row
;;                (rt-swap-own-kind: conj / assoc / other), where it ran three generic = tests of a string on every
;;                statement swap! attempt (11.7 % of atom-swap).
;; Scoreboard row (prim_rows.clj, verbatim): atom-swap — (swap! a + i). Expected: faster. NOTE its sum passes 2^31 at
;; i ~ 65,536, so at n = 100,000 about a third of its swaps leave rt-swap-add2's int32 arm for rt-try2: the add2 share of
;; this row grows less than linearly with n.
;; Micro rows:
;;   p8-swap-plus   (swap! a + 1) — the value stays an int32 for any n, so EVERY swap takes rt-swap-add2, and f_ksw's
;;                  word compare and rt-swap-own-kind each run once. All three commits. Expected: faster, more than
;;                  atom-swap.
;;   p8-swap-inc    (swap! a inc) — the 1-arg arm (k = 0, rt-try1): no add2, but the name is "inc" or vs.core/num-inc
;;                  (f_ksw's word compare) and the own-kind row. Isolates b263fd4a08e + 1613b23146b. Expected: faster.
;;   p8-swap-fnlit  (swap! a (fn [x] (+ x 1))) — no name: f_ksw returns before ksw_word and add2 never applies; only
;;                  rt-swap-own-kind's one row is new. The control: expected flat or slightly faster.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/p8.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/p8.clj -e '(perfc.lever-p8/-main "100000")'
(ns perfc.lever-p8)

(defn atom-swap [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))

(defn p8-swap-plus [n a] (reset! a 0) (loop [i 0] (if (< i n) (do (swap! a + 1) (recur (inc i))) @a)))
(defn p8-swap-inc [n a] (reset! a 0) (loop [i 0] (if (< i n) (do (swap! a inc) (recur (inc i))) @a)))
(defn p8-swap-fnlit [n a] (reset! a 0) (loop [i 0] (if (< i n) (do (swap! a (fn [x] (+ x 1))) (recur (inc i))) @a)))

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
        sa (atom 0)]                  ;; the micro rows' atom, an argument made here, reset to 0 at each run's start
    (row "atom-swap" n #(atom-swap n))
    (row "p8-swap-plus" n #(p8-swap-plus n sa))
    (row "p8-swap-inc" n #(p8-swap-inc n sa))
    (row "p8-swap-fnlit" n #(p8-swap-fnlit n sa))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))

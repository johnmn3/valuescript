;; lever P5 — walking a seq (docs/perf-research/GEOMEAN-LEVERS.md §4.2 P5, §4.2 P9 seal at the crossing). Commits:
;;   debc03671d3  kernel eve/list/hamt — seal at the crossing: a list root that next / rest makes is PENDING (its SHA 32
;;                zero bytes), sealed by list_seal_pending only when its digest is first needed. Before, list_rest
;;                allocated a root AND SHA-sealed it every step (28 % + 21 % of the next-only gate).
;;   fbd2c19ca55  analyzer — seq-loop-cursor (sc-loop-site): a loop binding s to (seq X) whose body reads s only as an
;;                if/when test, (first s) and (next s) in its own recur slot becomes, while X is a vector, an index loop
;;                over (nth X I nil); anything else runs the loop as written.
;;   9034a4ad4eb  analyzer — the list cursor: a kernel list (rt-kroot? / rt-klist?) is walked once into a builder
;;                (rt-lix) and the loop reads it by index (rt-seqat), where each (next s) made a list root.
;;   Test test/vs/seq_cursor_test.vs: walk-sum (loop [s (seq v) a 0] (if s (recur (next s) (+ a (first s))) a)) on a
;;   vector and on (apply list ...); walk-rest ((seq (rest s)) in the recur slot) "walks as written".
;; Scoreboard rows (prim_rows.clj, verbatim): list-walk (4.3-5.6 us an element; the list cursor, and the seal when it
;; does not apply), vec-seq-walk (the vector cursor). Their inner loop is walk-nested's shape. Expected: both much
;; faster (§4.2 ceiling 79 % / 71 %).
;; Micro rows:
;;   p5-hand-vec   the hand loop (loop [s (seq v) a 0] (if s (recur (next s) (+ a (first s))) a)) on a vector, seeded 0
;;                 — walk-sum exactly, the shape sc-loop-site matches. Expected: much faster.
;;   p5-hand-list  the same hand loop on a kernel list built at run time ((apply list ...), as the test's list arm).
;;                 Expected: much faster.
;;   p5-rest-list  (recur (seq (rest s)) ...) on the list — a read of s the cursor refuses (walk-rest), so it runs as
;;                 written: every step a list_rest, now a PENDING root with no SHA seal. Isolates debc03671d3 from the
;;                 cursor. Expected: faster (the seal's share), much less than p5-hand-list.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/levers/p5.clj 100000
;;   JVM:  clojure -M -i test/perf/levers/p5.clj -e '(perfc.lever-p5/-main "100000")'
(ns perfc.lever-p5)

(defn list-walk [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))
(defn vec-seq-walk [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq v) a acc] (if s (recur (next s) (+ a (first s))) a))) acc)))

(defn p5-walk [c] (loop [s (seq c) a 0] (if s (recur (next s) (+ a (first s))) a)))
(defn p5-hand-vec [n v] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (+ acc (p5-walk v))) acc)))
(defn p5-hand-list [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (+ acc (p5-walk l))) acc)))
(defn p5-rest-list [n l] (loop [k 0 acc 0] (if (< k (quot n 1000)) (recur (inc k) (loop [s (seq l) a acc] (if s (recur (seq (rest s)) (+ a (first s))) a))) acc)))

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
        v (vec (range 1000))
        l (apply list (range 1000))]
    (row "list-walk" n #(list-walk n l))
    (row "vec-seq-walk" n #(vec-seq-walk n v))
    (row "p5-hand-vec" n #(p5-hand-vec n v))
    (row "p5-hand-list" n #(p5-hand-list n l))
    (row "p5-rest-list" n #(p5-rest-list n l))
    (println "DONE")))

(when (seq *command-line-args*) (apply -main *command-line-args*))

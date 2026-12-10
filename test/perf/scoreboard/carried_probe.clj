;; carried_probe — NOT part of the scoreboard. The three allocation rows as they stood before 2026-12-10, with one change:
;; every iteration's value feeds a checksum (so nothing is dead), and the value is carried in the loop, not published.
;; This is what VS's whole-form escape analysis buys on user code that carries a small value between iterations: VS keeps
;; the fields in registers (about 1 ns an op); the JVM's escape analysis cannot scalar-replace a value merged at a loop
;; phi, so it allocates (12-16 ns). Real and legitimate; reported beside the board, not in its headline.
;;   VS:   VS_MAX_THREADS=1 bin/vs run test/perf/scoreboard/carried_probe.clj 100000
;;   JVM:  clojure -M -i test/perf/scoreboard/carried_probe.clj -e "(perfc.carried-probe/-main "1000000")"
(ns perfc.carried-probe)
(defrecord R [a b])
(defn record-new-c [n] (loop [i 0 r (R. 0 0) acc 0] (if (< i n) (recur (inc i) (R. i (bit-and acc 65535)) (+ acc (:a r) (:b r))) acc)))
(defn alloc-vec2-c [n] (loop [i 0 v [0 0] acc 0] (if (< i n) (recur (inc i) [i (bit-and acc 65535)] (+ acc (nth v 0) (nth v 1))) acc)))
(defn alloc-map2-c [n] (loop [i 0 m {:a 0 :b 0} acc 0] (if (< i n) (recur (inc i) {:a i :b (bit-and acc 65535)} (+ acc (:a m) (:b m))) acc)))
;; the frame-local atom the old atom-swap used: VS proves it local and turns swap! into a plain add (0.34 ns); the JVM CASes (17.9 ns)
(defn atom-swap-local [n] (let [a (atom 0)] (loop [i 0] (if (< i n) (do (swap! a + i) (recur (inc i))) @a))))
(defn tm [nm n g]
  (g) (g)
  (let [ts (loop [i 0 acc []] (if (< i 5) (let [t0 (System/nanoTime) _ (g) t1 (System/nanoTime)] (recur (inc i) (conj acc (- t1 t0)))) acc))]
    (println "CROW" nm (pr-str (g)) "min_ns_op" (/ (double (apply min ts)) n))))
(defn -main [& args]
  (let [n (parse-long (first args))]
    (tm "record-new-carried" n #(record-new-c n))
    (tm "alloc-vec2-carried" n #(alloc-vec2-c n))
    (tm "alloc-map2-carried" n #(alloc-map2-c n))
    (tm "atom-swap-local" n #(atom-swap-local n))
    (println "DONE")))
(when (seq *command-line-args*) (apply -main *command-line-args*))

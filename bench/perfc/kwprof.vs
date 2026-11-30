(ns perfc.kwprof)
;; Perf-C wave 8, THE KEYWORD PROBE: one row a process, for the gdb sampler (bench/perfc/sample.sh). args: <row> <n>
;;   kw-hit — vs.core/rt-hm-get3 of :b in a 3-key map (the kernel keyword probe, a hit), nil?-tested
;;   count  — vs.core/rt-count of the same map, the bare kernel row's floor
(defn kw-hit [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-hm-get3 m :b nil)) acc (inc acc))) acc)))
(defn floor-count [n m] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (if (nil? (vs.core/rt-count m)) acc (inc acc))) acc)))
(let [row (first *command-line-args*)
      n (parse-long (second *command-line-args*))
      m {:a 1 :b 2 :c 3}]
  (println row (cond (= row "kw-hit") (kw-hit n m)
                     (= row "count") (floor-count n m)
                     :else :unknown-row)))

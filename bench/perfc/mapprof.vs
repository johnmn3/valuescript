(ns perfc.mapprof)
;; Perf-C wave 8, THE MAP LITERAL: one row a process, for the gdb sampler. args: <row> <n>
;;   map-lit    — {:a i :b i} built each iteration, read by nil? through a let (no count: the zero-heap pass's bare-source
;;                regression in this base slows count of a literal; P4b's view serves only literal-key reads, not nil?)
;;   record-new — (R. i 2), the same
;;   loop-only  — the loop and the nil? test alone, the floor
(defrecord R [a b])
(defn map-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [m {:a i :b i}] (if (nil? m) acc (inc acc)))) acc)))
(defn record-new [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [r (R. i 2)] (if (nil? r) acc (inc acc)))) acc)))
(defn loop-only [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (let [m i] (if (nil? m) acc (inc acc)))) acc)))
(let [row (first *command-line-args*)
      n (parse-long (second *command-line-args*))]
  (println row (cond (= row "map-lit") (map-lit n)
                     (= row "record-new") (record-new n)
                     (= row "loop-only") (loop-only n)
                     :else :unknown-row)))

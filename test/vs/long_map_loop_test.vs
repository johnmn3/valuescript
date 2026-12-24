;; long_map_loop_test.vs — THE LONG MAP (analyzer.vs zl-loop-site kind 1 / zm-rw-step, 2026-12-19): a loop that assocs
;; into an empty map it owns, every key and value a long by its form, keeps them in a flat table and builds the map only
;; for an exit that reads more of it than its count. These are the loop's answers as written — the keys it holds, the
;; value each ended with, the order a small map's keys came in, what runs once an iteration — at sizes on both sides of
;; the table's growth (16 entries, then doubled) and of its last size (16,384), and the loops the rewrite must leave alone. Every expected value is
;; JVM Clojure 1.12's.
(ns long-map-loop-test
  (:require [clojure.test :refer [deftest is]]))

(defn cnt [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))
(defn sqs [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i (* i i))) m)))
(defn last-wins [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 7) i)) m)))
(defn neg-keys [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (- 0 i) (inc i))) m)))
(defn zero-key [] (loop [i 0 m {}] (if (< i 3) (recur (inc i) (assoc m 0 i)) [(count m) m])))
(defn wide-keys [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (* (- i 2) 2305843009213693952) i)) m)))
(defn by-count [n] (loop [m {}] (if (< (count m) n) (recur (assoc m (count m) (* 2 (count m)))) m)))
(defn summed [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 50) (+ i 1))) (reduce + 0 (vals m)))))
(defn got [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i (- 0 i))) [(get m 3) (get m n) (contains? m 0)])))
(defn key-order [] (loop [i 0 m {}] (if (< i 6) (recur (inc i) (assoc m (rem (+ 3 (* i 5)) 7) i)) (vec (keys m)))))
(defn evens [n] (loop [i 0 m {}] (if (< i n) (if (even? i) (recur (inc i) (assoc m i i)) (recur (inc i) m)) m)))
(defn tail-let [n] (loop [i 0 m {}] (if (< i n) (let [k (* 3 i) v (+ k 1)] (recur (inc i) (assoc m k v))) m)))
(defn spread [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (* i 1000003) i)) [(count m) (get m (* 7 1000003))])))
(defn colliding [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (* i 4294967296) i)) [(count m) (get m (* 5 4294967296))])))

;; an outer local in the key or the value: a long takes the table, anything else the loop as written
(defn scaled [n k] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i (* i k))) m)))
(defn shifted [n k] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (+ i k) i)) m)))

;; what an iteration runs, it runs once — the iteration that grows the table too
(defn effects [n]
  (let [c (atom 0)]
    (loop [i 0 m {}] (if (< i n) (do (swap! c inc) (recur (inc i) (assoc m i i))) [(deref c) (count m)]))))
(defn effects-arg [n]
  (let [c (atom 0)]
    (loop [s 0 m {}] (if (< s n) (recur (do (swap! c inc) (+ s 1)) (assoc m s s)) [(deref c) (count m)]))))

;; the table is the call's own
(defn repeated [k n] (loop [r 0 s 0] (if (< r k) (recur (inc r) (+ s (cnt n))) s)))
(defn keeps [n] (let [a (sqs n) b (sqs (+ n 1))] [a b (count a) (count b)]))

;; loops the rewrite leaves alone
(defn kw-keys [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (keyword (str "k" i)) i)) m)))
(defn str-vals [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i (str i))) m)))
(defn tally [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 3) (inc (get m (rem i 3) 0)))) m)))
(defn two-pairs [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i 1 (- 0 i) 2)) m)))
(defn own-count [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i i)) (let [count (fn [x] :mine)] (count m)))))

(deftest the-count-and-the-map
  (is (= [0 1 7 8 9 16 17 1000 1000] (mapv cnt [0 1 7 8 9 16 17 1000 5000])))
  (is (= {} (sqs 0)))
  (is (= {0 0} (sqs 1)))
  (is (= {0 0, 1 1, 2 4, 3 9, 4 16, 5 25, 6 36, 7 49} (sqs 8)) "a full first table")
  (is (= {0 0, 1 1, 2 4, 3 9, 4 16, 5 25, 6 36, 7 49, 8 64} (sqs 9)) "one past it")
  (is (= (into {} (map (fn [i] [i (* i i)]) (range 100))) (sqs 100)))
  (is (map? (sqs 20)))
  (is (= {0 0, 1 1, 2 4, :k 1} (assoc (sqs 3) :k 1)) "the exit's map is a map to assoc into")
  (is (= 81 (get (sqs 40) 9)))
  (is (= {0 14, 1 15, 2 16, 3 17, 4 18, 5 19, 6 13} (last-wins 20)) "a key's last value")
  (is (= {0 1, -1 2, -2 3} (neg-keys 3)))
  (is (= [1 {0 2}] (zero-key)) "the key 0 is a key")
  (is (= {-4611686018427387904 0, -2305843009213693952 1, 0 2, 2305843009213693952 3, 4611686018427387904 4} (wide-keys 5))))

(deftest reads-at-the-exit
  (is (= [0 2 4 6 8 10 12 14 16 18] (mapv (by-count 10) (range 10))))
  (is (= 48775 (summed 1000)))
  (is (= [-3 nil true] (got 10)))
  (is (= [3 1 6 4 2 0] (key-order)) "a small map's keys in the order they came")
  (is (= {0 0, 2 2, 4 4, 6 6, 8 8, 10 10} (evens 11)))
  (is (= {0 1, 3 4, 6 7, 9 10} (tail-let 4)))
  (is (= [5000 7] (spread 5000)))
  (is (= [3000 5] (colliding 3000)) "keys whose low halves are one number"))

(deftest an-outer-local-in-the-key-or-the-value
  (is (= {0 0, 1 3, 2 6, 3 9} (scaled 4 3)))
  (is (= {0 0.0, 1 0.5, 2 1.0} (scaled 3 0.5)) "a Double is no long: the loop as written")
  (is (= {10 0, 11 1, 12 2} (shifted 3 10)))
  (is (= {0.5 0, 1.5 1} (shifted 2 0.5))))

(deftest an-iteration-runs-once
  (is (= [0 0] (effects 0)))
  (is (= [8 8] (effects 8)))
  (is (= [9 9] (effects 9)))
  (is (= [16 16] (effects 16)))
  (is (= [17 17] (effects 17)) "the iteration that grew the table")
  (is (= [1000 1000] (effects 1000)))
  (is (= [17 17] (effects-arg 17))))

(deftest a-table-a-call
  (is (= 500000 (repeated 5000 100)) "five thousand tables made, grown and let go")
  (is (= [{0 0, 1 1, 2 4} {0 0, 1 1, 2 4, 3 9} 3 4] (keeps 3)) "one call's map is not the next call's"))

;; under a rebinding of assoc the loop answers what the loop as written answers (the twins take their map as an
;; argument, so no site owns it; long_buffer_loop_test.vs conj-rebound-takes-the-loop-as-written has what Clojure and VS
;; each answer)
(defn sqs-onto [m0 n] (loop [i 0 m m0] (if (< i n) (recur (inc i) (assoc m i (* i i))) m)))
(defn cnt-onto [m0 n] (loop [i 0 m m0] (if (< i n) (recur (inc i) (assoc m (rem i 1000) i)) (count m))))

(deftest assoc-rebound-takes-the-loop-as-written
  (let [r (with-redefs [assoc (fn [m k v] {k v})] [(sqs 3) (cnt 5)])
        w (with-redefs [assoc (fn [m k v] {k v})] [(sqs-onto {} 3) (cnt-onto {} 5)])]
    (is (= w r)))
  (is (= {0 0, 1 1, 2 4} (sqs 3)) "and the binding's end gives the loop its assoc back"))

(deftest loops-left-as-written
  (is (= {:k0 0, :k1 1, :k2 2} (kw-keys 3)))
  (is (= {0 "0", 1 "1"} (str-vals 2)))
  (is (= {0 4, 1 3, 2 3} (tally 10)))
  (is (= {0 2, 1 1, -1 2, 2 1, -2 2} (two-pairs 3)))
  (is (= :mine (own-count 3))))

(deftest a-long-run
  (is (= 1000 (cnt 100000)))
  (let [m (sqs 20000)]
    (is (= 20000 (count m)))
    (is (= 399960001 (get m 19999)))
    (is (= 2666466670000 (reduce + 0 (vals m))))))

;; a literal read with metadata is the accumulator as written (long_buffer_loop_test.vs a-literal-with-metadata)
(defn meta-of-map [n] (loop [i 0 m ^{:a 1} {}] (if (< i n) (recur (inc i) (assoc m i i)) (meta m))))
(defn meta-map-kept [n] (loop [i 0 m ^{:a 1} {}] (if (< i n) (recur (inc i) (assoc m (rem i 7) i)) m)))

(deftest a-literal-with-metadata
  (is (= {:a 1} (meta-of-map 3)))
  (is (= {:a 1} (meta-of-map 0)))
  (let [m (meta-map-kept 20)]
    (is (= {0 14, 1 15, 2 16, 3 17, 4 18, 5 19, 6 13} m))
    (is (= {:a 1} (meta m)))))

;; THE LAST SIZE: the table is one block, 16,384 entries at its largest (twice that is past the largest block the
;; allocator gives back). A loop that fills it goes on as the loop as written from what its recur was about to hand on:
;; the same keys, each with the value it ended with — a key the table held and a later assoc changed too
(defn ident [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i (* 2 i))) m)))
(defn distinct-count [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m i i)) (count m))))
(defn wrapped [n k] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (rem i 20000) (+ i k))) m)))

(deftest past-the-last-size
  (is (= 16383 (distinct-count 16383)))
  (is (= 16384 (distinct-count 16384)))
  (is (= 16385 (distinct-count 16385)))
  (is (= 40000 (distinct-count 40000)))
  (let [m (ident 20000)]
    (is (= 20000 (count m)))
    (is (= 0 (get m 0)))
    (is (= 32766 (get m 16383)))
    (is (= 32768 (get m 16384)))
    (is (= 39998 (get m 19999)))
    (is (= 399980000 (reduce + 0 (vals m)))))
  (let [m (wrapped 50000 7)]
    (is (= 20000 (count m)))
    (is (= 40007 (get m 0)) "a key the table held, assoc'd again after the loop went on as written")
    (is (= 49999 (+ (get m 9999) -7)))
    (is (= 30007 (get m 10000)))
    (is (= 39999 (+ (get m 19999) -7))))
  (is (= [17000 17000] (effects 17000)) "an iteration runs once on either side")
  (is (= 34000 (+ (distinct-count 17000) (distinct-count 17000))) "and the next call has its own table"))

;; long_buffer_loop_test.vs — THE LONG BUFFER (analyzer.vs zl-loop-site, 2026-12-19): a loop that conjes onto an empty
;; vector it owns, every element a long by its form, keeps the longs raw in a long array and builds the vector only for
;; an exit that reads more of it than its count. These are the loop's answers as written — what it conjes, in order, the
;; vector an exit sees, what runs once an iteration — at sizes on both sides of the array's growth (32, then doubled) and of its last size (122,877),
;; and the loops the rewrite must leave alone. Every expected value is JVM Clojure 1.12's.
(ns long-buffer-loop-test
  (:require [clojure.test :refer [deftest is]]))

(defn cnt [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v))))
(defn sq [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (* i i))) v)))
(defn sq-sum [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (* i i))) (reduce + 0 v))))
(defn ends [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (- 7 i))) [(count v) (first v) (peek v)])))
(defn fib [n] (loop [i 0 a 0 b 1 v []] (if (< i n) (recur (inc i) b (+ a b) (conj v a)) v)))
(defn evens [n] (loop [i 0 v []] (if (< i n) (if (even? i) (recur (inc i) (conj v i)) (recur (inc i) v)) v)))
(defn tail-let [n] (loop [i 0 v []] (if (< i n) (let [x (* 3 i) y (+ x 1)] (recur (inc i) (conj v y))) v)))
(defn by-count [n] (loop [v []] (if (< (count v) n) (recur (conj v (* 2 (count v)))) v)))
(defn thirds [n] (loop [i 0 v []] (cond (>= i n) v (= 0 (rem i 3)) (recur (inc i) (conj v (quot i 3))) :else (recur (inc i) v))))
(defn mid [n] (loop [i 0 v [] s 0] (if (< i n) (recur (inc i) (conj v (dec i)) (+ s i)) [s v])))
(defn two [n] (loop [i 0 a [] b []] (if (< i n) (recur (inc i) (conj a i) (conj b (- 0 i))) [a b])))
(defn lits [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v 4611686018427387904)) v)))
(defn negs [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (- -9223372036854775807 1))) v)))

;; an outer local in the element: a long takes the buffer, anything else the loop as written
(defn scaled [n k] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (* i k))) v)))
(defn from [start n] (loop [i start v []] (if (< i n) (recur (inc i) (conj v i)) v)))
(defn stepped [n step] (loop [i 0 x 0 v []] (if (< i n) (recur (inc i) (+ x step) (conj v x)) v)))

;; what an iteration runs, it runs once — the iteration that grows the array too
(defn effects [n]
  (let [c (atom 0)]
    (loop [i 0 v []] (if (< i n) (do (swap! c inc) (recur (inc i) (conj v i))) [(deref c) (count v)]))))
(defn effects-arg [n]
  (let [c (atom 0)]
    (loop [s 0 v []] (if (< s n) (recur (do (swap! c inc) (+ s 1)) (conj v s)) [(deref c) v]))))

;; loops the rewrite leaves alone
(defn strs [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (str i))) v)))
(defn dbls [n] (loop [i 0 x 1.5 v []] (if (< i n) (recur (inc i) (+ x 1) (conj v x)) v)))
(defn turns [n] (loop [i 0 x 0 v []] (if (< i n) (recur (inc i) (str x) (conj v x)) v)))
(defn nested-vec [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v [i])) v)))
(defn own-count [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (let [count (fn [x] :mine)] (count v)))))
(defn reads-nth [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v (if (< i 2) 1 (+ (nth v (- i 1)) (nth v (- i 2)))))) v)))
(defn shadow-let [n] (loop [i 0 v []] (if (< i n) (let [i (str "s" i)] (recur 100 (conj v i))) v)))

;; the buffer is the call's own: made again each time the loop is entered, let go when it ends
(defn rows [m n] (loop [r 0 acc []] (if (< r m) (recur (inc r) (conj acc (sq n))) acc)))
(defn repeated [k n] (loop [r 0 s 0] (if (< r k) (recur (inc r) (+ s (cnt n))) s)))
(defn keeps [n] (let [a (sq n) b (sq (+ n 1))] [a b (count a) (count b)]))

(deftest the-count-and-the-vector
  (is (= [0 1 7 8 9 16 17 1000] (mapv cnt [0 1 7 8 9 16 17 1000])))
  (is (= [] (sq 0)))
  (is (= [0] (sq 1)))
  (is (= [0 1 4 9 16 25 36 49] (sq 8)) "a full first array")
  (is (= [0 1 4 9 16 25 36 49 64] (sq 9)) "one past it")
  (is (= (mapv (fn [i] (* i i)) (range 100)) (sq 100)))
  (is (vector? (sq 20)))
  (is (= [0 1 4 :k] (conj (sq 3) :k)) "the exit's vector is a vector to conj onto")
  (is (= 81 (nth (sq 40) 9)))
  (is (= 332833500 (sq-sum 1000)))
  (is (= [20 7 -12] (ends 20)))
  (is (= [0 nil nil] (ends 0))))

(deftest more-than-one-carried-long
  (is (= [0 1 1 2 3 5 8 13 21 34 55 89] (fib 12)))
  (is (= 1779979416004714189 (peek (fib 90))))
  (is (= [0 2 4 6 8 10 12 14 16 18 20] (evens 21)))
  (is (= [1 4 7 10 13 16 19 22 25 28] (tail-let 10)))
  (is (= [0 2 4 6 8 10 12 14 16 18] (by-count 10)))
  (is (= [0 1 2 3 4 5 6] (thirds 20)))
  (is (= [45 [-1 0 1 2 3 4 5 6 7 8]] (mid 10)))
  (is (= [[0 1 2 3 4 5 6 7 8 9 10] [0 -1 -2 -3 -4 -5 -6 -7 -8 -9 -10]] (two 11)))
  (is (= [4611686018427387904 4611686018427387904 4611686018427387904] (lits 3)))
  (is (= [-9223372036854775808 -9223372036854775808] (negs 2))))

(deftest an-outer-local-in-the-element
  (is (= [0 3 6 9 12 15 18 21 24 27] (scaled 10 3)))
  (is (= [0.0 0.5 1.0 1.5] (scaled 4 0.5)) "a Double is no long: the loop as written")
  (is (= [5 6 7 8 9 10 11 12 13 14 15 16] (from 5 17)))
  (is (= [0.5 1.5 2.5] (from 0.5 3)))
  (is (= [0 7 14 21 28 35 42 49 56 63] (stepped 10 7)))
  (is (= [0 0.25 0.5 0.75] (stepped 4 0.25))))

(deftest an-iteration-runs-once
  (is (= [0 0] (effects 0)))
  (is (= [8 8] (effects 8)))
  (is (= [9 9] (effects 9)))
  (is (= [32 32] (effects 32)))
  (is (= [33 33] (effects 33)) "the iteration that grew the array")
  (is (= [1000 1000] (effects 1000)))
  (is (= [17 [0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16]] (effects-arg 17))))

(deftest loops-left-as-written
  (is (= ["0" "1" "2"] (strs 3)))
  (is (= [1.5 2.5 3.5] (dbls 3)))
  (is (= [0 "0" "0" "0"] (turns 4)))
  (is (= [[0] [1] [2]] (nested-vec 3)))
  (is (= :mine (own-count 3)))
  (is (= [1 1 2 3 5 8 13 21 34 55] (reads-nth 10)))
  (is (= ["s0"] (shadow-let 100))))

(deftest a-buffer-a-call
  (is (= [[0 1 4] [0 1 4]] (rows 2 3)))
  (is (= (vec (repeat 40 (mapv (fn [i] (* i i)) (range 20)))) (rows 40 20)))
  (is (= 5000000 (repeated 5000 1000)) "five thousand buffers made, grown and let go")
  (is (= [[0 1 4 9 16 25 36 49 64] [0 1 4 9 16 25 36 49 64 81] 9 10] (keeps 9)) "one call's vector is not the next call's"))

;; under a rebinding of conj the loop answers what the loop as written answers. The twins take their accumulator as an
;; argument, so no site owns it. (Clojure answers [[4] 1] for both. VS answers [[0 1 4] 5] for both: MEASURED
;; 2026-12-19, shipped pair 84d843e7bb4b9a9b, a rebinding of a core fn reaches no compiled call of it —
;; (with-redefs [conj (fn [v x] [x])] ((fn [v x] (conj v x)) [1 2] 3)) answers [1 2 3], Clojure [3].)
(defn sq-onto [v0 n] (loop [i 0 v v0] (if (< i n) (recur (inc i) (conj v (* i i))) v)))
(defn cnt-onto [v0 n] (loop [i 0 v v0] (if (< i n) (recur (inc i) (conj v i)) (count v))))

(deftest conj-rebound-takes-the-loop-as-written
  (let [r (with-redefs [conj (fn [v x] [x])] [(sq 3) (cnt 5)])
        w (with-redefs [conj (fn [v x] [x])] [(sq-onto [] 3) (cnt-onto [] 5)])]
    (is (= w r)))
  (is (= [0 1 4] (sq 3)) "and the binding's end gives the loop its conj back"))

(deftest a-long-run
  (is (= 100000 (cnt 100000)))
  (let [v (sq 100000)]
    (is (= 100000 (count v)))
    (is (= 9999800001 (nth v 99999)))
    (is (= 333328333350000 (reduce + 0 v)))))

;; a literal read with metadata is the accumulator as written: every conj carries the metadata, and neither a buffer nor
;; a transient keeps any. MEASURED before (shipped pair 84d843e7bb4b9a9b, the owned loop accumulator): each nil
(defn meta-of-longs [n] (loop [i 0 v ^{:a 1} []] (if (< i n) (recur (inc i) (conj v i)) (meta v))))
(defn meta-of-strs [n] (loop [i 0 v ^{:a 1} []] (if (< i n) (recur (inc i) (conj v (str i))) (meta v))))
(defn meta-kept [n] (loop [i 0 v ^{:a 1} []] (if (< i n) (recur (inc i) (conj v i)) v)))

(deftest a-literal-with-metadata
  (is (= {:a 1} (meta-of-longs 3)))
  (is (= {:a 1} (meta-of-strs 3)))
  (is (= {:a 1} (meta-of-longs 0)))
  (let [v (meta-kept 20)]
    (is (= (vec (range 20)) v))
    (is (= {:a 1} (meta v))))
  (is (nil? (meta (sq 3))) "and a literal without metadata answers a vector without any"))

;; THE LAST SIZE: the buffer is one block, and the allocator gives back no block past 983,040 B — 122,877 longs. A loop
;; that fills it goes on as the loop as written from what its recur was about to hand on: the same count, the same
;; vector, every other binding's value carried, each iteration run once on either side. (A buffer grown past that size
;; took memory nothing frees — MEASURED 2026-12-19, pair 8b2717b7d6ca5bf5, by hand: 1,048,600 B a call of 100,000.)
(deftest past-the-last-size
  (is (= 122876 (cnt 122876)))
  (is (= 122877 (cnt 122877)))
  (is (= 122878 (cnt 122878)))
  (is (= 250000 (cnt 250000)))
  (let [v (sq 130000)]
    (is (= 130000 (count v)))
    (is (= 15098511376 (nth v 122876)))
    (is (= 15098757129 (nth v 122877)))
    (is (= 16899740001 (peek v)))
    (is (= 732324883355000 (reduce + 0 v))))
  (is (= [123000 123000] (effects 123000)) "an iteration runs once on either side")
  (let [[c v] (effects-arg 123000)]
    (is (= 123000 c))
    (is (= 123000 (count v)))
    (is (= 122999 (peek v))))
  (let [[s v] (mid 123000)]
    (is (= 7564438500 s) "a binding after the accumulator's is carried")
    (is (= 123000 (count v)))
    (is (= 122998 (peek v))))
  (let [[a b] (two 123000)]
    (is (= 123000 (count a)))
    (is (= 123000 (count b)) "and a second accumulator, as written throughout")
    (is (= 122999 (peek a)))
    (is (= -122999 (peek b))))
  (is (= 246000 (repeated 2 123000)) "a loop that went on as written leaves the next call its own buffer"))

;; THE CHUNKS (analyzer.vs zl-cont-chunks, 2026-12-19): past the last size the loop goes on in more long arrays of that
;; size — 122,877, 245,754, 368,631 elements fill one, two, three — and an exit that reads more than the count makes
;; the vector of every chunk in order. The answers are the loop's as written: each count on both sides of a chunk's
;; edge, the elements at the edges, the other bindings carried, (count v) in the test, a recur that carries v as it is.
;; MEASURED before (pair c5e652db6eccf2eb, same box): the loop went on as written through a vector of the full buffer
;; — 300,000 conjs 447 ns an element where 100,000 ran 2.8, and one answering its vector 605
(deftest over-the-chunks
  (is (= 245753 (cnt 245753)))
  (is (= 245754 (cnt 245754)))
  (is (= 245755 (cnt 245755)))
  (is (= 368631 (cnt 368631)))
  (is (= 368632 (cnt 368632)))
  (let [v (sq 300000)]
    (is (= 300000 (count v)))
    (is (= 15098511376 (nth v 122876)))
    (is (= 15098757129 (nth v 122877)))
    (is (= 60394537009 (nth v 245753)))
    (is (= 60395028516 (nth v 245754)))
    (is (= 89999400001 (peek v)))
    (is (= 8999955000050000 (reduce + 0 v))))
  (is (= (vec (range 300000)) (from 0 300000)) "every element in its place")
  (is (= [250000 7 -249992] (ends 250000)))
  (let [v (by-count 250000)]
    (is (= 250000 (count v)) "(count v) in the test reads every chunk's elements")
    (is (= 491508 (nth v 245754))))
  (let [v (evens 600000)]
    (is (= 300000 (count v)) "a recur that carries v as it is")
    (is (= 491508 (nth v 245754)))
    (is (= 599998 (peek v))))
  (let [v (stepped 250000 3)]
    (is (= 250000 (count v)))
    (is (= 737265 (nth v 245755))))
  (let [[s v] (mid 250000)]
    (is (= 31249875000 s) "a binding after the accumulator's is carried")
    (is (= 249998 (peek v))))
  (is (= [250000 250000] (effects 250000)) "an iteration runs once on either side of each edge")
  (is (= 750000 (repeated 3 250000)) "each call frees its chunks and the next makes its own"))

;; THE FIRST TEST (analyzer.vs zl-first-test, 2026-12-19): the buffer is taken only by a run whose first test sends the
;; loop on a trip; a run of no trips, and a loop whose first test the entry cannot run, is the loop as written. The
;; answers are the same either way — these are the shapes on both sides of that test.
(defn down [n] (loop [k n v []] (if (pos? k) (recur (dec k) (conj v k)) v)))
(defn exit-first [n] (loop [i 0 v []] (if (>= i n) v (recur (inc i) (conj v i)))))
(defn from-to [lo hi] (loop [i lo v []] (if (< i hi) (recur (inc i) (conj v i)) v)))
(defn twice-n [n] (loop [i 0 v []] (if (< i (* 2 n)) (recur (inc i) (conj v i)) v)))
(defn until-eq [n] (loop [i 0 v []] (if (= i n) v (recur (inc i) (conj v (* 2 i))))))
(defn cond-head [n] (loop [i 0 v []] (cond (< i n) (recur (inc i) (conj v i)) :else [(count v) v])))
(defn by-count-map [n] (loop [m {}] (if (< (count m) n) (recur (assoc m (count m) 1)) m)))
(deftest the-first-test-leaves-the-answers-as-written
  (is (= [] (down 0)))
  (is (= [] (down -3)))
  (is (= [3 2 1] (down 3)))
  (is (= 100000 (count (down 100000))))
  (is (= [] (exit-first 0)))
  (is (= [0 1 2] (exit-first 3)))
  (is (= [] (from-to 5 5)))
  (is (= [] (from-to 7 2)))
  (is (= [-2 -1 0 1] (from-to -2 2)))
  (is (= [] (twice-n 0)))
  (is (= [0 1 2 3 4 5] (twice-n 3)))
  (is (= [] (until-eq 0)))
  (is (= [0 2 4] (until-eq 3)))
  (is (= [0 []] (cond-head 0)))
  (is (= [2 [0 1]] (cond-head 2)))
  (is (= [] (by-count 0)))
  (is (= [0 2 4] (by-count 3)))
  (is (= {} (by-count-map 0)))
  (is (= {0 1 1 1} (by-count-map 2)))
  (is (= [] (sq 0)) "no trips: the empty vector as written")
  (is (= [0 1 2] (from-to 0 2.5)) "a bound that is no integer: the loop as written")
  (is (= [0 1 2] (exit-first 2.5)))
  (is (thrown? ClassCastException (from-to 0 :x)) "a bound that is no number throws as the loop as written does"))

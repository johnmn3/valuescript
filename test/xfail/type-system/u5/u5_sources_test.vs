;; vs-test-timeout: 300
;; gaps: TS-U5.3
;; JVM RE-CHECK BEFORE GREEN. Operator, 2026-12-11, verbatim: "The expected values came from Babashka, not the JVM.
;; Clojure on the JVM is the reference, so they re-check those rows with the JVM before the tests move to green."
;; This file runs as it is on JVM Clojure (no-fuse the identity there; the command is the phase 0 receipt's §7).
;; Run so once on this branch: Clojure 1.12.0 on Java 21.0.13.1, 2026-12-11 7:47 PM ET, 224 assertions, 0 failures —
;; of which only g-runs-as-often-as-iterate-runs-it holds expected values: a site and its no-fuse twin are one form
;; on the JVM, and the allocation counts are vs.core's.
(ns u5-sources-test
  "Unit 5, step 3: the sources a site reads with no type table (docs/type-system/U5-fused-pipelines.md §2.4, §2.9, §8).
   A `(range …)` or an `(iterate g x)` written in a site is a counter or a loop local, never a carrier. Three claims.
   ANSWERS: each site answers what its `no-fuse` twin answers, over every shape of the parts — literal and bound,
   empty, descending, a non-int part (the seq walk over core's own range), the two-arity reduce, the step-less reduce,
   every sink, a size on each side of the parallel engine's threshold. ORDER: `g` runs as often as Clojure's Iterate
   runs it (n elements read are n - 1 calls) and in Clojure's order against the stage fns and the reducing fn; every
   expected value there is JVM Clojure 1.12.0's (the header's run; Babashka 1.13.231 printed the same). COST: a site's allocations do not grow with its source. Red today: the
   step-less reduce over a range walks the range's carrier, and a chain over an iterate is the lazy path, cells an
   element."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; the sites sit in top-level defns: the walk enters a defn's body, never a deftest's or an is's. sNN is the site, tNN
;; the same form under no-fuse.
;; ── a range whose parts are literals
(defn- s01 [] (reduce + 0 (map inc (range 10))))
(defn- t01 [] (no-fuse (reduce + 0 (map inc (range 10)))))
(defn- s02 [] (reduce + 0 (map inc (range 3 20 4))))
(defn- t02 [] (no-fuse (reduce + 0 (map inc (range 3 20 4)))))
(defn- s03 [] (reduce + 0 (map inc (range 20 3 -4))))
(defn- t03 [] (no-fuse (reduce + 0 (map inc (range 20 3 -4)))))
(defn- s04 [] (into [] (map inc (range 3 20 -1))))
(defn- t04 [] (no-fuse (into [] (map inc (range 3 20 -1)))))
(defn- s05 [] (into [] (map inc (range 20 3 4))))
(defn- t05 [] (no-fuse (into [] (map inc (range 20 3 4)))))
(defn- s06 [] (reduce + 0 (take 5 (map inc (range)))))
(defn- t06 [] (no-fuse (reduce + 0 (take 5 (map inc (range))))))
(defn- s07 [] (reduce + 0 (map inc (range 5 5))))
(defn- t07 [] (no-fuse (reduce + 0 (map inc (range 5 5)))))
;; ── a range whose parts are bound
(defn- s10 [n] (reduce + 0 (filter even? (map inc (range n)))))
(defn- t10 [n] (no-fuse (reduce + 0 (filter even? (map inc (range n))))))
(defn- s11 [a b] (transduce (comp (map inc) (take 4)) + 0 (range a b)))
(defn- t11 [a b] (no-fuse (transduce (comp (map inc) (take 4)) + 0 (range a b))))
(defn- s12 [a b] (into [] (comp (map inc) (filter even?)) (range a b)))
(defn- t12 [a b] (no-fuse (into [] (comp (map inc) (filter even?)) (range a b))))
(defn- s13 [n] (reduce + (map inc (range n))))
(defn- t13 [n] (no-fuse (reduce + (map inc (range n)))))
(defn- s14 [n] (count (filter even? (range n))))
(defn- t14 [n] (no-fuse (count (filter even? (range n)))))
(defn- s15 [n] (first (filter #(> % 5) (range n))))
(defn- t15 [n] (no-fuse (first (filter #(> % 5) (range n)))))
(defn- s16 [n] (some #(when (> % 3) %) (map inc (range n))))
(defn- t16 [n] (no-fuse (some #(when (> % 3) %) (map inc (range n)))))
(defn- s17 [n] (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) 0 (map inc (range n))))
(defn- t17 [n] (no-fuse (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) 0 (map inc (range n)))))
(defn- s18 [n] (reduce + 0 (map-indexed (fn [i x] (* i x)) (range 2 n))))
(defn- t18 [n] (no-fuse (reduce + 0 (map-indexed (fn [i x] (* i x)) (range 2 n)))))
(defn- s19 [n] (reduce + 0 (take-nth 3 (range n))))
(defn- t19 [n] (no-fuse (reduce + 0 (take-nth 3 (range n)))))
(defn- s20 [n] (reduce + 0 (mapcat (fn [i] [i i]) (range n))))
(defn- t20 [n] (no-fuse (reduce + 0 (mapcat (fn [i] [i i]) (range n)))))
(defn- s21 [n] (reduce + 0 (take-while #(< % n) (range))))
(defn- t21 [n] (no-fuse (reduce + 0 (take-while #(< % n) (range)))))
;; ── the step-less reduce over a range
(defn- s30 [n] (reduce + 0 (range n)))
(defn- t30 [n] (no-fuse (reduce + 0 (range n))))
(defn- s31 [n] (reduce * 1 (range 1 n)))
(defn- t31 [n] (no-fuse (reduce * 1 (range 1 n))))
(defn- s32 [a b] (reduce max -1 (range a b)))
(defn- t32 [a b] (no-fuse (reduce max -1 (range a b))))
(defn- s33 [n] (reduce - 0 (range n)))
(defn- t33 [n] (no-fuse (reduce - 0 (range n))))
(defn- s34 [n] (reduce + 0.5 (range n)))
(defn- t34 [n] (no-fuse (reduce + 0.5 (range n))))
(defn- s35 [n] (reduce + (range n)))
(defn- t35 [n] (no-fuse (reduce + (range n))))
(defn- s36 [n] (reduce bit-xor 0 (range n)))
(defn- t36 [n] (no-fuse (reduce bit-xor 0 (range n))))
;; ── an iterate
(defn- s40 [n] (transduce (comp (map inc) (take n)) + 0 (iterate inc 0)))
(defn- t40 [n] (no-fuse (transduce (comp (map inc) (take n)) + 0 (iterate inc 0))))
(defn- s41 [n] (reduce + 0 (take n (iterate inc 0))))
(defn- t41 [n] (no-fuse (reduce + 0 (take n (iterate inc 0)))))
(defn- s42 [n] (reduce + 0 (take-while #(< % n) (iterate #(* 2 %) 1))))
(defn- t42 [n] (no-fuse (reduce + 0 (take-while #(< % n) (iterate #(* 2 %) 1)))))
(defn- s43 [n] (first (filter #(> % n) (iterate #(* 3 %) 1))))
(defn- t43 [n] (no-fuse (first (filter #(> % n) (iterate #(* 3 %) 1)))))
(defn- s44 [m] (reduce + 0 (map :v (take 3 (iterate :next m)))))                   ;; g a keyword
(defn- t44 [m] (no-fuse (reduce + 0 (map :v (take 3 (iterate :next m))))))
(defn- s45 [k] (reduce + 0 (take 4 (iterate (partial + k) 1))))                    ;; g a call: bound once
(defn- t45 [k] (no-fuse (reduce + 0 (take 4 (iterate (partial + k) 1)))))
(defn- s46 [v] (let [g (fn [x] (* x x))] (reduce + 0 (take 3 (iterate g (count v))))))   ;; g a local, x a call
(defn- t46 [v] (let [g (fn [x] (* x x))] (no-fuse (reduce + 0 (take 3 (iterate g (count v)))))))
(defn- s47 [n] (into [] (take n) (iterate (fn [x] (* 2 x)) 1)))
(defn- t47 [n] (no-fuse (into [] (take n) (iterate (fn [x] (* 2 x)) 1))))

;; ── how often, and when, g runs
(defn- g-calls [n]
  (let [c (atom 0)]
    [(transduce (take n) + 0 (iterate (fn [x] (swap! c inc) (inc x)) 0)) @c]))
(defn- g-calls-chain [n]
  (let [c (atom 0)]
    [(reduce + 0 (take n (iterate (fn [x] (swap! c inc) (inc x)) 0))) @c]))
(defn- g-order []
  (let [log (atom [])]
    (transduce (comp (map (fn [x] (swap! log conj [:m x]) x)) (take 3))
               (completing (fn [a x] (swap! log conj [:f x]) (+ a x)))
               0
               (iterate (fn [x] (swap! log conj [:g x]) (inc x)) 0))
    @log))

(def ^:private ends [0 1 2 7 10 100 4095 4096 5000 -3 2.5])
(def ^:private int-ends [0 1 2 7 10 100 4095 4096 5000 -3])
(def ^:private spans [[3 10] [10 3] [0 0] [-5 5] [2147483646 2147483650]])

(deftest a-written-range-answers-its-unfused-twin
  (testing "literal parts: an end, a step up, a step down, a step the wrong way, no end, an empty span"
    (is (= (t01) (s01)))
    (is (= (t02) (s02)))
    (is (= (t03) (s03)))
    (is (= (t04) (s04)))
    (is (= (t05) (s05)))
    (is (= (t06) (s06)))
    (is (= (t07) (s07))))
  (testing "a bound end, both sides of the engine's 4,095; a non-int end takes core's range"
    (doseq [n ends]
      (is (= (t10 n) (s10 n)) (str "reduce over filter / map, n = " n))
      (is (= (t13 n) (s13 n)) (str "the two-arity reduce, n = " n))
      (is (= (t14 n) (s14 n)) (str "count, n = " n))
      (is (= (t15 n) (s15 n)) (str "first, n = " n))
      (is (= (t16 n) (s16 n)) (str "some, n = " n))
      (is (= (t17 n) (s17 n)) (str "a literal rf that stops, n = " n))
      (is (= (t19 n) (s19 n)) (str "take-nth, n = " n))
      (is (= (t20 n) (s20 n)) (str "mapcat, n = " n))))
  (testing "a bound start and end"
    (doseq [[a b] (conj spans [1.5 6])]
      (is (= (t11 a b) (s11 a b)) (str "transduce with take, " a " to " b)))
    (doseq [[a b] spans]
      (is (= (t12 a b) (s12 a b)) (str "into, " a " to " b))
      (is (= (t32 a b) (s32 a b)) (str "the step-less max, " a " to " b))))
  (testing "counted steps and a range with no end"
    (doseq [n int-ends]
      (is (= (t18 n) (s18 n)) (str "map-indexed, n = " n))
      (is (= (t21 n) (s21 n)) (str "take-while over (range), n = " n)))))

(deftest a-step-less-reduce-over-a-range-answers-its-unfused-twin
  (doseq [n ends]
    (is (= (t30 n) (s30 n)) (str "+, n = " n))
    (is (= (t33 n) (s33 n)) (str "-, n = " n))
    (is (= (t34 n) (s34 n)) (str "+ from 0.5, n = " n))
    (is (= (t35 n) (s35 n)) (str "the two-arity +, n = " n)))
  (doseq [n [0 1 2 7 15 -3]]
    (is (= (t31 n) (s31 n)) (str "*, n = " n))
    (is (= (t36 n) (s36 n)) (str "bit-xor, n = " n))))

(deftest a-written-iterate-answers-its-unfused-twin
  (doseq [n [0 1 2 5 50]]
    (is (= (t40 n) (s40 n)) (str "transduce with take, n = " n))
    (is (= (t41 n) (s41 n)) (str "a take chain, n = " n))
    (is (= (t42 n) (s42 n)) (str "take-while, n = " n))
    (is (= (t43 n) (s43 n)) (str "first of a filter, n = " n))
    (is (= (t47 n) (s47 n)) (str "into with take, n = " n)))
  (let [m {:v 1 :next {:v 2 :next {:v 3 :next nil}}}]
    (is (= 6 (t44 m) (s44 m))))
  (is (= (t45 3) (s45 3)))
  (is (= (t46 [1 2]) (s46 [1 2]))))

(deftest g-runs-as-often-as-iterate-runs-it
  ;; Clojure's Iterate computes (g x) when the element after x is read: n elements read are n - 1 calls
  (is (= [0 0] (g-calls 0)))
  (is (= [0 0] (g-calls 1)))
  (is (= [3 2] (g-calls 3)))
  (is (= [0 0] (g-calls-chain 1)))
  (is (= [3 2] (g-calls-chain 3)))
  (is (= [[:m 0] [:f 0] [:g 0] [:m 1] [:f 1] [:g 1] [:m 2] [:f 2]] (g-order))))

(deftest a-written-source-builds-no-carrier
  (doseq [[nm p a b] [["a step-less reduce over a range" s30 1000 3000000]
                      ["a take chain over an iterate" s41 5 50]
                      ["a take transducer over an iterate" s40 5 50]]]
    (testing nm
      (let [[_ a1] (allocs #(p a))
            [_ a2] (allocs #(p b))]
        (is (= a1 a2) (str nm ": " a1 " allocations for " a ", " a2 " for " b))))))

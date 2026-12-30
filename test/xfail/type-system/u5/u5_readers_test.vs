;; vs-test-timeout: 300
;; gaps: TS-U5.1 TS-U5.4
;; WRITTEN 2026-12-18, NOT BUILT, NOT RUN: no assertion of this file has been evaluated on any pair, and none of its
;; rows has been run on JVM Clojure. Its written expected values are few and are Clojure's by reading, not by a run:
;; [40 40] (a count realizes its whole sequence, so each of 40 elements meets the stage once), [1000 2000] (the even
;; numbers of 1..2000 and 1..4000), and every?'s true / false / true. They take the JVM re-check the unit's other
;; written values took before this file moves. Every other row compares a site with its `no-fuse` twin.
(ns u5-readers-test
  "Unit 5, the readings written 2026-12-18 (docs/type-system/U5-fused-pipelines.md §8, the 2026-12-18 entry): an into
   whose stages are pure, which the parallel engine may take, on both sides of the engine's 4,095; the nest of mapv /
   filterv read as one into; `(count (sequence XF X))`; `every?` over a chain; and a transduce whose reducing fn is a
   literal of two arities. Each site answers what its `no-fuse` twin answers, and the scalar readings allocate the
   same over 2,000 elements as over 4,000."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

;; the sites sit in top-level defns: the walk enters a defn's body, never a deftest's or an is's. sNN is the site, tNN
;; the same form under no-fuse.
;; ── an into the engine may take: its sequential arm keeps the owned builder, its engine arm makes its own
(defn- s01 [v] (into [] (comp (map inc) (filter even?)) v))
(defn- t01 [v] (no-fuse (into [] (comp (map inc) (filter even?)) v)))
(defn- s02 [v] (into [] (map inc) v))
(defn- t02 [v] (no-fuse (into [] (map inc) v)))
(defn- s03 [v] (into #{} (map inc) v))
(defn- t03 [v] (no-fuse (into #{} (map inc) v)))
(defn- s04 [v] (into {} (map (fn [x] [x (inc x)])) v))
(defn- t04 [v] (no-fuse (into {} (map (fn [x] [x (inc x)])) v)))
(defn- s05 [n] (into [] (comp (map inc) (filter even?)) (range n)))
(defn- t05 [n] (no-fuse (into [] (comp (map inc) (filter even?)) (range n))))
;; ── the four nests of mapv / filterv
(defn- s10 [v] (mapv inc (filterv even? v)))
(defn- t10 [v] (no-fuse (mapv inc (filterv even? v))))
(defn- s11 [v] (filterv even? (mapv inc v)))
(defn- t11 [v] (no-fuse (filterv even? (mapv inc v))))
(defn- s12 [v] (mapv inc (mapv inc v)))
(defn- t12 [v] (no-fuse (mapv inc (mapv inc v))))
(defn- s13 [v] (filterv even? (filterv pos? v)))
(defn- t13 [v] (no-fuse (filterv even? (filterv pos? v))))
(defn- s14 [v] (->> v (filterv even?) (mapv inc)))
(defn- t14 [v] (no-fuse (->> v (filterv even?) (mapv inc))))
;; ── count of a sequence view
(defn- s20 [v] (count (sequence (comp (map inc) (filter even?)) v)))
(defn- t20 [v] (no-fuse (count (sequence (comp (map inc) (filter even?)) v))))
(defn- s21 [v] (count (sequence (map inc) v)))
(defn- t21 [v] (no-fuse (count (sequence (map inc) v))))
(defn- s22 [v] (let [c (atom 0)] [(count (sequence (map (fn [x] (swap! c inc) x)) v)) @c]))
(defn- t22 [v] (let [c (atom 0)] (no-fuse [(count (sequence (map (fn [x] (swap! c inc) x)) v)) @c])))
;; ── every? over a chain
(defn- s30 [v] (every? even? (map inc v)))
(defn- t30 [v] (no-fuse (every? even? (map inc v))))
(defn- s31 [k v] (every? #(< % k) (filter odd? v)))
(defn- t31 [k v] (no-fuse (every? #(< % k) (filter odd? v))))
(defn- s32 [k v] (every? (partial > k) (map inc v)))            ;; the predicate a call: bound once
(defn- t32 [k v] (no-fuse (every? (partial > k) (map inc v))))
(defn- s33 [v] (every? identity (map (fn [x] (when (< x 5) x)) v)))   ;; a nil output ends it
(defn- t33 [v] (no-fuse (every? identity (map (fn [x] (when (< x 5) x)) v))))
(defn- s34 [v] (let [c (atom 0)] [(every? even? (map (fn [x] (swap! c inc) x) v)) @c]))
(defn- t34 [v] (let [c (atom 0)] (no-fuse [(every? even? (map (fn [x] (swap! c inc) x) v)) @c])))
;; ── a transduce whose reducing fn is a literal of two arities
(defn- s40 [v] (transduce (comp (filter even?) (map inc)) (fn ([a] a) ([a x] (+ a x))) 0 v))
(defn- t40 [v] (no-fuse (transduce (comp (filter even?) (map inc)) (fn ([a] a) ([a x] (+ a x))) 0 v)))
(defn- s41 [v] (transduce (map inc) (fn ([a] (* 2 a)) ([a x] (+ a x))) 0 v))                 ;; the completion runs once
(defn- t41 [v] (no-fuse (transduce (map inc) (fn ([a] (* 2 a)) ([a x] (+ a x))) 0 v)))
(defn- s42 [v] (transduce (map inc) (fn ([a] [a]) ([a x] (if (> x 50) (reduced a) (+ a x)))) 0 v))   ;; and after a stop
(defn- t42 [v] (no-fuse (transduce (map inc) (fn ([a] [a]) ([a x] (if (> x 50) (reduced a) (+ a x)))) 0 v)))
(defn- s43 [v] (transduce (map inc) (fn ([] 100) ([a] a) ([a x] (+ a x))) 0 v))               ;; a zero arity nobody calls
(defn- t43 [v] (no-fuse (transduce (map inc) (fn ([] 100) ([a] a) ([a x] (+ a x))) 0 v)))
(defn- s44 [v] (transduce (comp (map inc) (take 3)) (fn ([a] a) ([a x] (+ a x))) 0 v))
(defn- t44 [v] (no-fuse (transduce (comp (map inc) (take 3)) (fn ([a] a) ([a x] (+ a x))) 0 v)))
(defn- s45 [n v] (transduce (comp (map inc) (take n)) (fn ([a] a) ([a x] (+ a x))) 0 v))      ;; a bound count: the transduce site
(defn- t45 [n v] (no-fuse (transduce (comp (map inc) (take n)) (fn ([a] a) ([a x] (+ a x))) 0 v)))
(defn- s46 [n] (transduce (comp (filter even?) (map inc)) (fn ([a] a) ([a x] (+ a x))) 0 (range n)))
(defn- t46 [n] (no-fuse (transduce (comp (filter even?) (map inc)) (fn ([a] a) ([a x] (+ a x))) 0 (range n))))

(def ^:private sizes [0 1 2 7 100 4095 4096 5000 20000])

(deftest an-into-the-engine-may-take-answers-its-unfused-twin
  (doseq [n sizes]
    (let [v (vec (range n))]
      (is (= (t01 v) (s01 v)) (str "into [] of map / filter, " n " elements"))
      (is (= (t02 v) (s02 v)) (str "into [] of map, " n " elements"))
      (is (= (t03 v) (s03 v)) (str "into #{}, " n " elements"))
      (is (= (t04 v) (s04 v)) (str "into {}, " n " elements"))
      (is (= (t05 n) (s05 n)) (str "into [] over a written range, n = " n))))
  (testing "the answer is a vector, a set and a map, not a builder"
    (is (vector? (s01 (vec (range 5000)))))
    (is (set? (s03 (vec (range 5000)))))
    (is (map? (s04 (vec (range 5000)))))))

(deftest a-nest-of-mapv-and-filterv-answers-its-unfused-twin
  (doseq [n [0 1 3 100 5000]]
    (let [v (vec (range n))]
      (is (= (t10 v) (s10 v)) (str "mapv of filterv, " n))
      (is (= (t11 v) (s11 v)) (str "filterv of mapv, " n))
      (is (= (t12 v) (s12 v)) (str "mapv of mapv, " n))
      (is (= (t13 v) (s13 v)) (str "filterv of filterv, " n))
      (is (= (t14 v) (s14 v)) (str "the threaded nest, " n))
      (is (vector? (s10 v))))))

(deftest a-counted-sequence-view-is-never-built
  (doseq [n sizes]
    (let [v (vec (range n))]
      (is (= (t20 v) (s20 v)) (str "count of a sequence of map / filter, " n))
      (is (= (t21 v) (s21 v)) (str "count of a sequence of map, " n))))
  (testing "allocations do not grow with the source"
    (let [v1 (vec (range 2000)) v2 (vec (range 4000))
          [r1 a1] (allocs #(s20 v1))
          [r2 a2] (allocs #(s20 v2))]
      (is (= [1000 2000] [r1 r2]))
      (is (= a1 a2) (str a1 " allocations at 2,000, " a2 " at 4,000")))))

(deftest an-impure-stage-is-left-to-the-library
  (let [v (vec (range 40))]
    (is (= [40 40] (t22 v) (s22 v)))
    (is (= (t34 v) (s34 v)))
    (is (= (t34 [2 4 5 6 8]) (s34 [2 4 5 6 8])))))

(deftest every-over-a-chain-answers-its-unfused-twin
  (doseq [v [[] [1] [1 3 5] [1 2 3] [2 4 6] (vec (range 1 5000 2)) (vec (range 5000))]]
    (is (= (t30 v) (s30 v)) (str "every? even? of map inc, " (count v) " elements"))
    (is (= (t31 100 v) (s31 100 v)) (str "a literal predicate over a filter, " (count v)))
    (is (= (t32 100 v) (s32 100 v)) (str "a predicate that is a call, " (count v)))
    (is (= (t33 v) (s33 v)) (str "a nil output, " (count v))))
  (testing "the answer is true or false, never the predicate's own value"
    (is (true? (s30 [1 3 5])))
    (is (false? (s30 [1 2 3])))
    (is (true? (s30 []))))
  (testing "allocations do not grow with the source"
    (let [v1 (vec (range 1 4000 2)) v2 (vec (range 1 8000 2))
          [r1 a1] (allocs #(s30 v1))
          [r2 a2] (allocs #(s30 v2))]
      (is (= [true true] [r1 r2]))
      (is (= a1 a2) (str a1 " allocations at 2,000, " a2 " at 4,000")))))

(deftest a-two-arity-literal-rf-answers-its-unfused-twin
  (doseq [n sizes]
    (let [v (vec (range n))]
      (is (= (t40 v) (s40 v)) (str "filter / map, " n))
      (is (= (t41 v) (s41 v)) (str "a completion that doubles, " n))
      (is (= (t42 v) (s42 v)) (str "a stop, then the completion, " n))
      (is (= (t43 v) (s43 v)) (str "three clauses, " n))
      (is (= (t44 v) (s44 v)) (str "a literal take, " n))
      (is (= (t46 n) (s46 n)) (str "a written range, n = " n))))
  (doseq [n [0 -1 1 2 5]]
    (is (= (t45 n [1 2 3]) (s45 n [1 2 3])) (str "a bound take count, n = " n)))
  (testing "allocations do not grow with the source"
    (let [v1 (vec (range 2000)) v2 (vec (range 4000))
          [_ a1] (allocs #(s40 v1))
          [_ a2] (allocs #(s40 v2))]
      (is (= a1 a2) (str a1 " allocations at 2,000, " a2 " at 4,000")))))

;; par_seed_in_place_test.vs — perf-C (2026-11-30): PAR's sequential arm is F1's loop over the site AS WRITTEN.
;; par-emit (analyzer.vs) bound the site's INIT and F to let temps for the engine and handed the temps to the sequential
;; site too. F1 reads a number-literal INIT and a fn-literal F off the form: from a temp the accumulator is boxed on
;; every update and F is a call by value an element. MEASURED before (perfc/base e5f849e10a, wasmtime 45.0.1, one
;; thread, n = 100,000; ns and allocations an element, PAR on against VS_PAR=0): (reduce + 0 (map f (range n)))
;; 738 / 1.34 against 1.3 / 0; (count (filter even? (map f (range n)))) 443 / 0.67 against 11.7 / 0.
;; Pinned as allocation counts (deterministic on any box). A range is no counted source (core.vs prog-h-fold-counted?),
;; so each site here runs PAR's sequential arm at any worker count. Every answer is JVM Clojure 1.12's.
;; The sites sit in top-level defns: F1 walks a defn's body, never a deftest's or an is's.
(ns par-seed-in-place-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn f [x] (+ x 3))
(defn sum-map [n] (reduce + 0 (map f (range n))))
(defn count-sink [n] (count (filter even? (map f (range n)))))
(defn map-idx [n] (reduce + 0 (map-indexed (fn [i x] (+ i x)) (range n))))
(defn closing [n] (let [k 7] (reduce + 0 (map #(+ % k) (filter even? (range n))))))
(defn xd [n] (transduce (comp (map f) (filter even?)) + 0 (range n)))
(defn fn-lit [n] (reduce (fn [a x] (+ a (* 2 x))) 0 (map f (range n))))
(defn seed-local [n s] (reduce + s (map f (range n))))
(defn two-arity [n] (reduce + (map f (range n))))

(defn allocs [g]
  (vs.core/start-alloc-tracking)
  (let [r (g)] [r (reduce + (map :allocs (vs.core/stop-alloc-tracking)))]))

(deftest the-sequential-arm-keeps-a-literal-seed-unboxed
  (let [[r a] (allocs (fn [] (sum-map 10000)))]
    (is (= 50025000 r))
    ;; before: 13,400 (1.34 an element)
    (is (< a 200)))
  (let [[r a] (allocs (fn [] (closing 10000)))]
    (is (= 25030000 r))
    (is (< a 200)))
  (let [[r a] (allocs (fn [] (xd 10000)))]
    (is (= 25015000 r))
    (is (< a 200)))
  (let [[r a] (allocs (fn [] (map-idx 10000)))]
    (is (= 99990000 r))
    (is (< a 200))))

(deftest the-sequential-arm-runs-a-fn-literal-f-inline
  (let [[r a] (allocs (fn [] (count-sink 10000)))]
    (is (= 5000 r))
    ;; before: 3,365 (0.67 an element: one box a counted element)
    (is (< a 200)))
  (let [[r a] (allocs (fn [] (fn-lit 10000)))]
    (is (= 100050000 r))
    (is (< a 200))))

(deftest every-other-seed-and-arity-answers-as-written
  (testing "a seed that is no literal keeps its temp"
    (is (= 50025005 (seed-local 10000 5)))
    (is (= 50025000.5 (seed-local 10000 0.5))))
  (testing "the two-arity reduce reads its first element as the seed"
    (is (= 50025000 (two-arity 10000)))
    (is (= 0 (reduce + (map f (range 0)))))
    (is (= 3 (two-arity 1))))
  (testing "small and empty sources"
    (is (= 0 (sum-map 0)))
    (is (= 0 (count-sink 0)))
    (is (= 3 (sum-map 1)))))

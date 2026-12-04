;; par_ordered_steps_test.vs — perf-C (2026-11-30): PAR never splits a chain that holds an order-dependent step.
;; The engine (analyzer.vs par-emit) runs a site's whole chain over each slice of a counted seed. map-indexed's index,
;; take's and take-nth's count and take-while's stop restart at every slice, so a split chain holding one answered
;; wrong. MEASURED before (tree 3bfc095ecd, pair f7a16406d0478f27, 4 cores): the museum's spectral_norm at n = 50
;; printed "2.139115328" against JVM Clojure's "1.274193837" (right with VS_PAR=0 or VS_MAX_THREADS=1).
;; Every step fn here is a user fn, so PAR calls each site heavy and splits from two elements; every seed is a vector
;; (a counted source: core.vs prog-h-fold-counted?). The split happens only with more than one worker, and `vs test` runs
;; one thread (auto_par_scan_test.vs), where this file passes before the fix too. The run that shows the defect:
;;   vs run --max-threads 4 test/vs/par_ordered_steps_test.vs
;; BEFORE the fix, that run on the shipped pair: 16 passed, 11 failed — every map-indexed case ((= 316 36): each index
;; read as 0), take-while over a seed whose elements pass again after one fails ((= 5 30)), and both spectral cases.
;; take and take-nth passed before too (their sites did not reach the split); they stay here as the class's pins.
;; Every answer is JVM Clojure 1.12's. No Java interop below, so the file also runs on a probe pair.
;; The sites sit in top-level defns: F1 walks a defn's body, never a deftest's or an is's.
(ns par-ordered-steps-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn a [i j] (/ 1.0 (+ (quot (* (+ i j) (+ i j 1)) 2) i 1)))
(defn w [j x] (+ (* 10 j) x))
(defn sq [x] (* x x))
(defn small? [x] (< x 20))

(defn idx-sum [v] (reduce + 0 (map-indexed w v)))
(defn idx-sum2 [v] (reduce + (map-indexed w v)))
(defn idx-closing [v i] (reduce + (map-indexed (fn [j x] (* (a i j) x)) v)))
(defn idx-after-filter [v] (reduce + 0 (map-indexed w (filter odd? (map sq v)))))
(defn take-sum [v] (reduce + 0 (take 3 (map sq v))))
(defn take-nth-sum [v] (reduce + 0 (take-nth 3 (map sq v))))
(defn take-while-sum [v] (reduce + 0 (take-while small? (map sq v))))
;; the count as a local, not a literal: the slot PAR judges holds a symbol
(defn take-k-sum [v k] (reduce + 0 (take k (map sq v))))
(defn take-nth-k-sum [v k] (reduce + 0 (take-nth k (map sq v))))
(defn plain-sum [v] (reduce + 0 (map sq v)))

;; the museum's spectral_norm (test/perf/museum/c13-rosetta-numeric/spectral_norm.vs): the ratio its answer is the root of
(defn mul-av [v n] (mapv (fn [i] (reduce + (map-indexed (fn [j x] (* (a i j) x)) v))) (range n)))
(defn mul-atv [v n] (mapv (fn [i] (reduce + (map-indexed (fn [j x] (* (a j i) x)) v))) (range n)))
(defn mul-atav [v n] (mul-atv (mul-av v n) n))
(defn spectral [n]
  (let [[u v] (nth (iterate (fn [[u _]] (let [v (mul-atav u n)] [(mul-atav v n) v])) [(vec (repeat n 1.0)) nil]) 10)]
    (/ (reduce + (map * u v)) (reduce + (map * v v)))))
(defn near? [want got] (let [d (- want got)] (< (if (< d 0) (- d) d) 1.0e-9)))

(def v8 [1 2 3 4 5 6 7 8])
(def v100 (vec (range 100)))
(def v5k (vec (range 5000)))

(deftest map-indexed-keeps-the-whole-seeds-index
  (testing "fewer than 65 elements: one element a slice"
    (is (= 316 (idx-sum v8)))
    (is (= 316 (idx-sum2 v8)))
    (is (= 144 (idx-after-filter v8))))
  (testing "65 elements and more: 4·W slices"
    (is (= 54450 (idx-sum v100)))
    (is (= 137472500 (idx-sum v5k)))
    (is (= 178900 (idx-after-filter v100))))
  (testing "an fn literal that closes over a local"
    (is (near? 1.141025641025641 (idx-closing [1.0 2.0 4.0 8.0] 2))))
  (testing "empty and one element"
    (is (= 0 (idx-sum [])))
    (is (= 7 (idx-sum [7])))))

(deftest take-take-nth-and-take-while-count-over-the-whole-seed
  (is (= 14 (take-sum v8)))
  (is (= 5 (take-sum v5k)))
  (is (= 25 (take-sum [5])))
  (is (= 66 (take-nth-sum v8)))
  (is (= 112761 (take-nth-sum v100)))
  (is (= 30 (take-while-sum v8)))
  (is (= 30 (take-while-sum v5k)))
  (testing "a seed whose elements pass again after the first that fails: take-while is not filter"
    (is (= 5 (take-while-sum [1 2 9 3 4])))
    (is (= 5 (take-while-sum (vec (concat [1 2 9] (range 100)))))))
  (testing "the count held by a local"
    (is (= 14 (take-k-sum v8 3)))
    (is (= 5 (take-k-sum v100 3)))
    (is (= 66 (take-nth-k-sum v8 3)))
    (is (= 112761 (take-nth-k-sum v100 3)))))

(deftest a-chain-with-no-ordered-step-still-answers-right
  (is (= 204 (plain-sum v8)))
  (is (= 328350 (plain-sum v100)))
  (is (= 41654167500 (plain-sum v5k))))

(deftest the-museums-spectral-norm
  ;; before the fix, at four workers: 4.575814… at n = 50 (the museum printed its root, 2.139115328)
  (is (near? 1.6130176190135865 (spectral 8)))
  (is (near? 1.6235699342056973 (spectral 50))))

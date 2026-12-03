;; zh_bare_source_test.vs — perf-C (2026-11-30): a count or a last written directly over a bare fresh source is not a
;; zero-heap site. The releasing walk (analyzer.vs zh-sp-site) took any terminal over a "provably fresh" value, with or
;; without a pipeline stage between them. Over a bare source it has nothing to release, and the walk and its guard
;; cost far more than the terminal as written.
;; MEASURED before (the pair landed at be0250104688, builder 4ce95931a56eed7f, one worker, n = 20,000; ns and
;; allocations an op, old shipped pair f7a16406 -> that pair; with VS_ZH=0 that pair reads as the old one):
;;   (count [i i])              2,165 /  2 ->  44,551 /  36
;;   (count {:a i :b i})       16,393 / 27 -> 109,796 / 117
;;   (count #{i (inc i)})      15,822 / 27 ->  81,591 /  78
;;   (last [i i])               3,592 /  3 ->  45,251 /  37
;;   (count (range 8))         26,445 / 25 ->  98,087 /  88
;;   (count (vec (list i i)))  18,304 / 17 ->  60,458 /  51
;; Pinned as allocation counts (deterministic on any box): each bound sits between the old count and the walk's.
;; A reduce over a bare source was level (24 allocations both) and a count over a pipeline is still a site; both are
;; pinned by their answers. Every answer is JVM Clojure 1.12's. The sites sit in top-level defns.
(ns zh-bare-source-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn count-vec-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count [i i]))) acc)))
(defn count-map-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count {:a i :b i}))) acc)))
(defn count-set-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count #{i (inc i)}))) acc)))
(defn last-vec-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (last [i i]))) acc)))
(defn count-range [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (range 8)))) acc)))
(defn count-vec-call [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (vec (list i i))))) acc)))
(defn reduce-vec-lit [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (reduce + 0 [i i]))) acc)))
(defn count-pipe [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (count (filter even? (map inc [i i i]))))) acc)))
;; coordinator 2026-12-03: a reduce over a bare (range n) / (vec …) — the elements' op is one element
(def m100 (zipmap (range 100) (range 100)))
(defn reduce-range-map [n] (count (reduce (fn [m i] m) m100 (range n))))
(defn reduce-vec-map [n] (count (reduce (fn [m i] m) m100 (vec (range n)))))

;; [answer allocations-an-op] of n ops
(defn allocs [n g]
  (vs.core/start-alloc-tracking)
  (let [r (g n)] [r (/ (double (reduce + (map :allocs (vs.core/stop-alloc-tracking)))) n)]))

(deftest a-count-or-a-last-over-a-bare-source-is-as-written
  (let [[r a] (allocs 1000 count-vec-lit)] (is (= 2000 r)) (is (< a 6)))      ;; old 2, the walk 36
  (let [[r a] (allocs 1000 count-map-lit)] (is (= 2000 r)) (is (< a 50)))     ;; old 27, the walk 117
  (let [[r a] (allocs 1000 count-set-lit)] (is (= 2000 r)) (is (< a 50)))     ;; old 27, the walk 78
  (let [[r a] (allocs 1000 last-vec-lit)] (is (= 499500 r)) (is (< a 8)))     ;; old 3, the walk 37
  (let [[r a] (allocs 1000 count-range)] (is (= 8000 r)) (is (< a 45)))       ;; old 25, the walk 88
  (let [[r a] (allocs 1000 count-vec-call)] (is (= 2000 r)) (is (< a 30))))   ;; old 17, the walk 51

;; MEASURED before (pair 63aa10fb255a6be2, n = 5,000): the releasing walk over (range n) 28,608 allocations, 5.7 an
;; element; the kernel's counted loop as written 924, 0.18 an element. Over (vec (range n)) the walk read 28,933, 5.8
;; an element, about 1,070 of them the vector's own build (classes 7–12).
(deftest a-reduce-over-a-bare-held-source-is-as-written
  (let [[r a] (allocs 5000 reduce-range-map)] (is (= 100 r)) (is (< a 1)))   ;; the walk 5.7
  (let [[r a] (allocs 5000 reduce-vec-map)] (is (= 100 r)) (is (< a 1))))    ;; the walk 5.8

(deftest the-other-terminals-answer-as-before
  (testing "a reduce over a bare literal"
    (is (= 999000 (reduce-vec-lit 1000))))
  (testing "a count over a pipeline"
    (is (= 1500 (count-pipe 1000))))
  (testing "empty and one-element sources"
    (is (= 0 (count [])))
    (is (= 0 (count {})))
    (is (nil? (last [])))
    (is (= 7 (last [7])))
    (is (= 0 (count (range 0))))))

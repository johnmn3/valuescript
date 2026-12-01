(ns assoc-staging-scratch-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Wave 8, P1 part 2 — THE ASSOC STAGING (hamt.vs hm_assoc_off): the value slot, the key hash and the count-delta cookie
;; one assoc stages are spans of thread_word.vs thw_hma_scratch, this thread's one block, where each assoc claimed and
;; freed three: one class-4 (64 B) and two class-3 (32 B).
;; MEASURED before (release-2-perf @ d1d430745fdc, pair ae0d1731, bench/perfc/runs-2026-11-30/
;; p1-assoc-class-allocs-base.txt): 1,000 single-key assocs onto a 3-key map claimed class 3 x 5,000, class 4 x 2,001,
;; class 5 x 4,002, class 7 x 1,001, class 8 x 1,000. After: class 3 at most 3,100 and class 4 at most 1,100 (two
;; class-3 and one class-4 claims an assoc gone). The answers: every assoc reads back, the staging reused call after call.
;; No Java interop.

(defn- by-class [f]
  (start-alloc-tracking)
  (f)
  (into {} (map (fn [r] [(:cls r) (:allocs r)]) (stop-alloc-tracking))))

(deftest assoc-claims-no-staging-blocks
  (let [m {:a 1 :b 2 :c 3}
        c (by-class #(dotimes [i 1000] (assoc m :d i)))]
    (is (<= (get c 3 0) 3100) (str "class-3 claims over 1,000 assocs: " (get c 3 0) " (before 5,000)"))
    (is (<= (get c 4 0) 1100) (str "class-4 claims over 1,000 assocs: " (get c 4 0) " (before 2,001)"))))

(deftest assoc-answers-hold
  (testing "a chain of assocs, each read back — the staging is rewritten by every call"
    (let [m (reduce (fn [m i] (assoc m (keyword (str "k" i)) i)) {} (range 200))]
      (is (= 200 (count m)))
      (is (= (range 200) (map #(get m (keyword (str "k" %))) (range 200))))))
  (testing "replacing a value keeps the count (the cookie reads 0)"
    (let [m (assoc {:a 1 :b 2} :a 9)]
      (is (= 2 (count m)))
      (is (= 9 (:a m)))))
  (testing "keys of several kinds"
    (let [ks ["s" 7 :kw [1 2] #{:x} nil 1.5 \c]
          m (reduce (fn [m k] (assoc m k [k])) {} ks)]
      (is (= (count ks) (count m)))
      (is (every? #(= [%] (get m %)) ks)))))

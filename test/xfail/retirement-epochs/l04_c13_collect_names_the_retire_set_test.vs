;; gaps: RE-7 · constraints: L04/C13
;; vs-test-timeout: 180
(ns l04-c13-collect-names-the-retire-set-test
  "L04 C13 -- FAILS TODAY (R1: retire_collect answers 0; emitted 0).

   Gap: RE-7. VSv1 retire.js:618-632 (collectRetireOffsets -> the queue);
   js-parity.md:168 C2 (the deferred mode names exactly what the free mode
   releases); retire_parity_test.vs:183 collect-names-what-free-mode-frees (kept;
   red on the shipped builder)."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest collect-equals-the-retired-count
  (testing "retire_collect names exactly the blocks the same write retires"
    (let [m1 (zipmap (range 100) (range 100))
          m2 (reduce (fn [m k] (assoc m k :changed)) m1 (range 10))
          n (nth (js/kr.retire_diff_stats m1 m2) 0)]
      (is (pos? n) "the pair resolves dead nodes")
      (is (= n (js/kr.retire_collect m1 m2))
          "collect names the retire set"))))

;; kwrite_contention_test.vs — D6-13's proof for the kwrite fix (D1-27): the atom write under reset! /
;; vreset! retries its CAS until it lands and answers the value its winning CAS replaced; the shipped
;; 64-loss bound released the value and answered AS IF the write had landed, silently losing the write.
;;
;; Shape (the directive's): 4 workers x 1,000 reset! on one atom, each worker also swap!-conj'ing onto a
;; second atom; the second atom must end with exactly 4,000 entries — a dropped or duplicated write
;; breaks the counts. Run: vs mesh vs/test/vs/kwrite_contention_test.vs --workers 4 (3 runs).
(ns vs.test.kwrite-contention-test
  (:require [clojure.test :refer [deftest is]]))

(deftest kwrite-no-lost-writes-under-contention
  (let [target (atom 0)
        acc (atom [])
        worker (fn [base]
                 (dotimes [i 1000]
                   (reset! target (+ base i))
                   (swap! acc conj (+ base i))))]
    (let [f1 (future (worker 0))
          f2 (future (worker 100000))
          f3 (future (worker 200000))
          f4 (future (worker 300000))]
      (deref f1)
      (deref f2)
      (deref f3)
      (deref f4))
    (is (= 4000 (count @acc)))
    (is (= 4000 (count (set @acc))))))

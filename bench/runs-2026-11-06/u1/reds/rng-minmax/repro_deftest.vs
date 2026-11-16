;; rung_minmax_test.vs's own trip: its two-longs deftest calling min-max-mix (plain top-level calls of it compile; this deftest
;; walled `X 4 0 1425 min` on the probe pair — the same F3r compiler-side min). AFTER THE FIX: `1 passed, 0 failed`.
(ns rung-minmax-test (:require [clojure.test :refer [deftest is testing]]))
(defn min-max-mix [a b] (loop [i 0 acc 0] (if (< i 1) (recur (inc i) (+ (* 1000 (min a b)) (max a b))) acc)))
(deftest t (is (= 3007 (min-max-mix 3 7))))

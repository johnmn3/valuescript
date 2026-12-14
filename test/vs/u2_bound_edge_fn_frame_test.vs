(ns u2-bound-edge-fn-frame-test
  "THE BOUND EDGE (docs/type-system/U2-unboxing.md §5.1) in a rung frame that holds a fn literal, on the probe pair's
   builder. On probe pair 3 of ts/unit-3 (0d074b4530809dab, tree f8ea299d286, over the base 9fdefce30cc) the edge took
   such a loop (VS_RUNG=why: `LB-ON fn/1 slot=2`). Its long copy still compared through the generic vs.core/num-lt and
   handed it the T1 carry raw, so every module holding the shape was invalid wasm: wasm-validate read `type mismatch in
   call, expected [i32, i32] but got [i32, i64]`, the engine's build exited 72, and so did any test file that compiled
   one (u3_ownership_test, u3_cell_map_test). The producer was w5-lb-env. Its rung long for the bound was appended, and
   w5-env-get answers the first match, so the bound's host entry stood (U2 §5.1's correction note of 2026-12-14,
   12:30 PM ET). This file compiles at all only when the long copy's compare is the rung's own."
  (:require [clojure.test :refer [deftest is testing]]))

;; the bound a let-bound local (dotimes's n__), the frame holding a fn literal
(defn let-bound [n] (let [v (volatile! 0) g (fn [] @v)] (dotimes [i n] (vswap! v + i)) (g)))
;; the bound a parameter, the same frame
(defn param-bound [n] (let [v (volatile! 0) g (fn [] @v)] (loop [i 0] (when (< i n) (vswap! v + i) (recur (inc i)))) (g)))
;; the smallest repro: a fn literal beside the loop, nothing captured
(defn fn-beside [n] (let [g (fn [] 1) v (volatile! 0)] (dotimes [i n] (vswap! v inc)) (+ (g) @v)))
;; d.vs, the repro as found (/var/tmp/u3/shrink/d.vs): it prints each i, then answers (g)
(defn d-shape [n] (let [g (fn [] 1)] (dotimes [i n] (println i)) (g)))

(deftest the-bound-edge-in-a-fn-frame
  (testing "a Long bound takes the long copy"
    (is (= 45 (let-bound 10)))
    (is (= 45 (param-bound 10)))
    (is (= 11 (fn-beside 10)))
    (is (= 1 (d-shape 3)))
    (is (= 4999950000 (let-bound 100000))))
  (testing "anything else takes the boxed copy"
    (is (= 10 (let-bound 4.5)))
    (is (= 10 (param-bound 4.5)))
    (is (= 0 (let-bound -1)))
    (is (= 1 (fn-beside 0)))))

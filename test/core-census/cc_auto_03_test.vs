;; CC-AUTO-03 — `auto-par>>` dispatches parallel-safe groups over workers.
;;
;; Severity: missing (gap doc §12-F).
;; Steps: (auto-par>> (range 10000) (map inc) (filter odd?) (reduce +)) on workers;
;;   assert the value is correct and that map/filter groups ran on worker threads
;;   (observed via vs.thread/thread-worker?) while stateful transducers fused sequentially.
;; Expected (VSv1): like auto>> but parallel-safe groups go through pmap; stateful
;;   transducers stay sequential (1b37d45e:src/vs/macros.js:1603, :2231).
;; HOSTLESS HALF ONLY (L09 round 5, M1): the value, and every element visited once. `th/thread-worker?` is false on the one
;; hostless thread, so "the groups ran on workers" is the mesh row `l09-cc-auto-03-mesh` (vs/wasm-threads/tests/run.py, program
;; progs/l09_cc_auto_03.vs: `--only l09-cc-auto-03-mesh`). Measured before the split, chain18 gen2 + member link: 2 passed, 1 failed
;; (the `every? true?` line).
(ns cc-auto-03-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.thread :as th]))

(deftest auto-par>>-parallel-dispatch
  (testing "value matches the sequential computation"
    (let [expected (reduce + (sequence (comp (map inc) (filter odd?)) (range 10000)))]
      (is (= expected (auto-par>> (range 10000) (map inc) (filter odd?) (reduce +))))))
  (testing "an observing map/filter group visits every element once (worker placement: mesh row l09-cc-auto-03-mesh)"
    ;; literal steps, as VSv1's auto-par>> takes them (macros.js:1603): a bare symbol bound to a composed transducer is a step
    ;; `(xf coll)`, not a transducer -- the first draft's `xf` symbol answered 0 and visited nothing, MEASURED 2026-10-14 on
    ;; chain18's gen2 (probes dbg-a: `(auto-par>> (range 200) xf (reduce +))` -> 0, visited 0)
    (let [visited (atom 0)]
      (is (= (reduce + (sequence (comp (map inc) (filter odd?)) (range 200)))
             (auto-par>> (range 200)
                         (map (fn [x] (let [_ (swap! visited inc)] (inc x))))
                         (filter odd?)
                         (reduce +))))
      (is (= 200 @visited) "every element visited exactly once"))))

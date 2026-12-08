;; gaps: RE-1 · constraints: L04/C9
;; vs-test-timeout: 180
(ns l04-c09-mode-2-frees-immediately-test
  "L04 C9 -- FAILS TODAY (R4-shaped: js/kr.retire_free_stats does not exist;
   by reading, mode 2 frees nothing: rt_node_out :507-510 ignores the mode).

   Gap: RE-1. VSv1 core.js:4091-4098 (_retireNewTree -> retireTreeDiff 'free'),
   epoch-gc/README.md:91 invariant 9 (CAS-failed allocations are immediately freed,
   not retired -- no reader has seen them). re_nf1 and re_m9 (source-text parses of
   the mode digit) are deleted; this tests behaviour through the new row."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- cnt [] (js/kr.retire_counters))
(defn- cg [v i] (nth v i))

(deftest a-free-mode-diff-frees-under-a-pin
  (testing "mode 2 frees the positional dead set immediately, under any pin"
    (let [m1 (zipmap (range 100) (range 100))
          m2 (reduce (fn [m k] (assoc m k :changed)) m1 (range 10))
          c0 (cnt)
          e (js/kr.retire_begin_read)]
      (js/kr.retire_epoch_inc)
      (let [s (js/kr.retire_free_stats m1 m2)
            emitted (cg s 0)]
        (is (pos? emitted) "mode 2 resolves dead nodes")
        (js/kr.retire_end_read e)
        (let [c1 (cnt)]
          (is (= [emitted 0 0]
                 [(- (cg c1 8) (cg c0 8))
                  (- (cg c1 1) (cg c0 1))
                  (- (cg c1 0) (cg c0 0))])
              "freed-mode2 rises by the emitted count; nothing retired, nothing listed"))))))

;; aset_retention_test.vs — O4 (vs-eve-ops, 2026-11-04): an overwritten array slot lets its old value go.
;;
;; MEASURED on main's pair d96a5aa51e72963b (vs/bench/runs-2026-11-04/o4 on claude/vs-eve-ops-o4): storing a fresh box
;; (an integer past the 4,095 box table) into one slot of a local (make-array 1), 1M / 2M / 4M times, peaks at 93.9 /
;; 144.0 / 243.9 MB — about 52 B retained per store — while the same fresh box held in a loop local stays flat at 34.5 MB.
;; THE STORE RULE (program_runtime.vs pstore) holds new and releases old only when the container is counted; a local
;; make-array is not, and the value stored into it has escaped the frame's last-use free, so every overwritten box stays
;; until exit. nqueen stores three such values per step: N=13 687 MB (200.8 MB on 2026-10-08), N=14 rc 134 at the 2 GiB
;; slab (it ran at 1,273 MB). The tally rig expects the replaced value freed for an uncounted container (S-STORE).
(ns aset-retention-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live-blocks [] (reduce + (:live (:classes (m/snapshot)))))

;; The stored values start past 65,535 (2026-12-04): since THE WIDE TABLE (2026-11-22, program_runtime.vs $bc_wide) every
;; integer of -1024..-1 and 4096..65535 boxes once into a permanent slot, never freed, so a loop over 5000.. leaves the
;; table's first fills live — MEASURED on the landed pair (source c50888b67): 100,000 stores of 5000 + i left 62,083 live
;; blocks (60,536 of them the table's), of 70000 + i left 778, and of 5000 + i again (the table filled) 657.
(defn- store-loop [n]
  (let [a (make-array 1)]
    (loop [i 0] (if (< i n) (do (aset a 0 (+ 70000 i)) (recur (inc i))) (aget a 0)))))

(defn- local-loop [n]
  (loop [i 0 v 70000] (if (< i n) (recur (inc i) (+ 70000 i)) v)))

(deftest overwritten-slot-lets-go
  (testing "control: the same fresh boxes held in a loop local leave nothing behind (the instrument sees reclamation)"
    (let [b (live-blocks)]
      (is (= 169999 (local-loop 100000)))
      (is (< (- (live-blocks) b) 1000))))
  (testing "100,000 fresh boxes stored over one slot of a local array leave under 1,000 live blocks"
    (let [b (live-blocks)]
      (is (= 169999 (store-loop 100000)))
      (is (< (- (live-blocks) b) 1000)))))

(deftest shared-box-survives-one-overwrite
         (testing
           "(B)-hazard pin (DO-7 [4]): the same box stored into two local (uncounted) arrays, one slot overwritten — the box stays live under reclamation pressure, because each store took its own hold and the overwrite gives back only its own"
           (let [a (make-array 1)
                 b (make-array 1)]
             (let [box (vector 5001 5002 5003)]
               (aset a 0 box)
               (aset b 0 box)
               (aset a 0 5004))
             (store-loop 100000)
             (is (= [5001 5002 5003] (aget b 0))))))

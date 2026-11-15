;; vs-test-timeout: 120
(ns retire-sweep-cells-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L02 C3. The retired list owns cells no registry row shares. Regression: RT_RETIRED_BASE_OFF / N_OFF / CAP_OFF
;; (492 / 496 / 500) sat on SS_REG_SLOT (492), KI_SLOT (496) and program_runtime.vs's self-slot counter (500); the
;; first L02 move (504 / 508) sat on the ANODE aux table (504) and the core-name roster (508), both literal cells
;; of program_runtime.vs (port-gap-analysis recheck_retirement-epochs: "492 (sstruct) is latent, 496 (kmap intern
;; root) is live; the sweep's N store would overwrite the kmap root"; the second pair is the the B2).
;; VSv1: the retired list is its own structure, disjoint from every other registry (core.js _retireQueue).
;;
;; A retire while a reader is pinned (js/kr.retire_begin_read ... js/kr.retire_epoch_inc, then
;; js/kr.retire_diff_stats old new nil = rt_run mode 0 = rt_retire_enqueue; the shape of
;; test-xfail/retirement-epochs/re_m1a) claims the list region through RT_RETIRED_BASE_OFF and counts through
;; RT_RETIRED_N_OFF instead of freeing at once. With a live struct (492) and a live kmap (496) a retire on a
;; kernel whose list cells are those cells corrupts them: the list's "base" is the sstruct registry root, its
;; count increments the kmap root. The five cells read here are every cell the retired list has ever sat on or
;; next to; none may change. Only mmap/i32 and the existing retire probes are used, so the file runs on the
;; committed builder as on a rebuilt one.
;;
;; MEASURED (2026-10-12): on the committed builder this file PASSES for want of a way to fail: the pinned-reader
;; retire above leaves the five cells unchanged there, and retire_sweep has no program caller (the retirement
;; work's RE-C2 / RE-M1). The defect is observable on the kernel-direct leg: kernel.wasm over
;; a shared memory, five distinct values planted at 492 (pointing at a zeroed region), 496 (3), 500, 504 and 508,
;; the epoch advanced four times, retire_sweep() called: the unfixed kernel (retired-list cells 492/496) rewrites
;; 496 from 3 to 0 (the kmap root clobbered); the rebuilt kernel (cells 664/668) leaves all five intact. This file is
;; the program-level guard that bites once L04 wires the sweep and the enqueue; it moves to vs/test/vs/ when a gen-1
;; run with those rows reads PASS. The header-map gate's overlap rule is the static red-first evidence.

(defstruct retire-probe-sx :a :b)

(def cells [492 496 500 504 508])

(defn- read-cells [] (mapv (fn [c] (mmap/i32 c)) cells))

(deftest retire-leaves-the-cells-it-once-sat-on
  (testing "a retire leaves SS_REG_SLOT 492, KI_SLOT 496, the self-slot counter 500, the aux table 504 and the roster 508 intact"
    (let [s (struct retire-probe-sx 1 2)                                   ;; 492 live
          m (into {} (map (fn [i] [(keyword (str "k" i)) i]) (range 20)))  ;; 496 live
          v (vec (range 40))
          before (read-cells)
          e (js/kr.retire_begin_read)]
      (try
        (dotimes [_ 5]
          (js/kr.retire_epoch_inc)
          (js/kr.retire_diff_stats v (conj v 40) nil))
        (finally (js/kr.retire_end_read e)))
      (is (= before (read-cells)))
      (is (= 1 (:a s)))
      (is (= 20 (count m))))))

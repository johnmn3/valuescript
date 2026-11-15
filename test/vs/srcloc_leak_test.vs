;; vs-test-timeout: 300
;; srcloc_leak_test.vs — the pin for R14's leak (1) (D6-28, fixed D10-4 on claude/mm-a10-locs-leak): a source-location
;; state replaced by $srcbegin or $srcclear is freed with its field atoms (the +16 table atom and its HAMT, the six
;; atoms @+32..+52), counted through the kernel's own receipts (vs.memstat: live blocks per class).
;;
;; Before the fix the tally read a 'LOCS' block as an unknown leaf (tally.vs tl_edges had no case for it), so every
;; replaced state stayed with all its atoms: a begin + clear cycle left two states and their atoms behind. After it a
;; replaced state's last drop parks it, and the flush (2+ epochs behind the oldest pinned reader) frees it and lets its
;; atoms go. The test advances the epoch and sweeps, then requires the live-block growth over N cycles to be below N —
;; less than one block a cycle, where the leak left many.
;;
;; Run: vs test srcloc_leak (a pair whose kernel carries the fix; on a pair without it this reads FAIL by design)
(ns srcloc-leak-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]
            [vs.reader :as rd]
            [vs.ir :as ir]))

(defn- live [] (reduce + (:live (m/classes))))

;; begin + clear only: a READ inside the loop places position records ('LOCR'), which are run keepers by design
;; (tally_permanent after their fields, D6-27 F3) — counting them measured the records, not the states. MEASURED
;; (vs run of this loop, 200 cycles, 2026-11-02): with a read per cycle the landed pair 5816fee1 grew 404 and the
;; shipped ee761ffa 661; begin + clear alone, 5816fee1 grew 4 and ee761ffa 274
(defn- cycle! [name]
  (rd/rt-loc-begin name)
  (ir/vs-clear-ir-source-positions))

(defn- settle! []
  (dotimes [_ 4] (vs.core/rt-epoch-inc))
  (dotimes [_ 3] (vs.core/rt-sweep)))

(deftest replaced-states-are-freed
  (testing "N begin + clear cycles leave fewer than N live blocks behind once the epoch moves on"
    (dotimes [i 10] (cycle! "warm.vs"))
    (settle!)
    (let [n 200
          before (live)]
      (dotimes [i n] (cycle! "cycle.vs"))
      (settle!)
      (let [grown (- (live) before)]
        (is (< grown n) (str "live blocks grew by " grown " over " n " cycles"))))))

(deftest recording-still-reads-back-after-clears
  (testing "a cleared state keeps the session's arms (lent with a hold) and a fresh begin records"
    (rd/rt-loc-begin "after.vs")
    (ir/vs-clear-ir-source-positions)
    (rd/rt-loc-begin "after2.vs")
    (let [fv (rd/read-string-all "(+ 1 2)" nil)]
      (is (= [1 1 1 8 nil 1] (rd/rt-loc-of (nth fv 0))))
      (is (= "after2.vs" (ir/vs-current-source-file))))))

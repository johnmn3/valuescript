(ns frame-create-slots-nil-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Act 5 wat-port recursion lane (D5-42, 2026-10-31): `frame-create` (program-runtime `prog:frame-create/2`, $fcre) hands
;; out EVERY slot nil (0). The slots are the builder's fields: in a scoped frame the first slot store rides the
;; frame-store rule (leg:r.ss -> kernel tally_store), whose K6 arm publishes an uncounted block an open log noted, and that
;; publish walks every slot below the count — so a slot no store has reached yet was read as an edge. MEASURED before (the
;; shipped pair 4ad65be3's wat-port tool, `fns program_runtime.vs 2500 1 --keystream`): a fresh CONS frame's stale slot
;; named a live half-built vector; the walk published it from nowhere, the vector's next element went uncounted and was
;; freed under its holder, and the reused block closed a cycle — `call stack exhausted`. Receipts:
;; docs/port-gap-closure/coordination/data/model-migration/act5-watport-recursion/.
;;
;; The pin reads each fresh frame's slots BEFORE any store, in a loop whose previous iteration filled a frame of the same
;; size with live block references and let it go (the iteration's scope frees it; the allocator hands the block out
;; again): a stale word reads non-zero.

(def TK 0x46435354)                     ;; 'FCST' — a typekey nothing dispatches on

(defn- unwritten-nonzero
  "how many of the k slots of a fresh frame read non-zero before any store"
  [b k]
  (loop [j 0 z 0] (if (< j k) (recur (inc j) (if (= 0 (frame-slot-int b j)) z (inc z))) z)))

(defn- stale-slots
  "n rounds: a fresh frame of k slots is read before any store, then every slot is pointed at a live block; the sum of
   the non-zero reads"
  [n k]
  (loop [i 0 bad 0]
    (if (< i n)
      (let [b (frame-create TK k)
            z (unwritten-nonzero b k)]
        (loop [j 0] (when (< j k) (frame-set-slot-offset b j (frame-create TK 1)) (recur (inc j))))
        (recur (inc i) (+ bad z)))
      bad)))

(deftest a-fresh-frame-reads-nil-in-every-slot
  (testing "a frame of the LZSQ / CONS sizes (3 and 2 slots), round after round over the previous round's freed frame"
    (is (= 0 (stale-slots 300 3)))
    (is (= 0 (stale-slots 300 2))))
  (testing "wider frames (the analyzer's scope frames are 4 to 9 slots)"
    (is (= 0 (stale-slots 200 5)))
    (is (= 0 (stale-slots 200 9))))
  (testing "a fresh frame's count is the asked count, every slot nil"
    (let [b (frame-create TK 6)]
      (is (= 6 (frame-count b)))
      (is (= 0 (unwritten-nonzero b 6))))))

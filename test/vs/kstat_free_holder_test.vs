;; A RECEIPT A HOLDER COUNTS IS THE HOLDER'S (program_runtime.vs rt-kstat-free, THE TALLY'S RULE of retire.vs mode 2).
;; The kstat rows (rt-kstat-tier, rt-kstat-adopted, rt-kstat-c15, …) hand out a block read with rt-kstat-at and released
;; with rt-kstat-free. A `let` that binds the receipt holds it (a count); rt-kstat-free used to free it under that count
;; (free_block_off's tl_forget erased it), so the binding's drop was a drop of a freed block — the UNHELD counter, index 6
;; of (:counters (vs.memstat/tally)) — or, once the block was handed out again, a drop that landed on its new occupant.
;; MEASURED before (2026-12-05, chat01's recorded Durable Object turns through aegis.broker.main/handle): the working-set
;; policy's rt-kstat-adopted receipt, freed so from a read row's tick inside a request, answered the first cas-root 403
;; claim/signature, 403 claim/unknown-principal, or trapped `out of bounds memory access`, by where the tick fell.
(ns kstat-free-holder-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- unheld [] (nth (:counters (m/tally)) 6))

(defn- receipts [n]
  (loop [i 0 ok true]
    (if (< i n)
      ;; the policy's shape (vs.base.net.pages -memory-policy, kstat-tier): a closure over the receipt, freed in a finally
      (let [s (vs.core/rt-kstat-tier)
            w (fn [i] (vs.core/rt-kstat-at s i))
            r (try (w 8) (finally (vs.core/rt-kstat-free s)))]
        ;; something of the receipt's class made after the free: the block a stale drop would land on
        (let [t (vs.core/rt-kstat-tier)]
          (vs.core/rt-kstat-free t))
        (recur (inc i) (and ok (pos? r))))
      ok)))

(def u0 (unheld))
(def ran (let [u (vs.core/rt-unit-begin)
               r (receipts 200)]
           (vs.core/rt-unit-end u)
           r))
(def u1 (unheld))

(deftest a-bound-receipt-is-freed-by-its-holder
  (testing "the receipts answer (rt-kstat-at 8: this slab's claimed regions)"
    (is (true? ran)))
  (testing "no drop of a freed receipt: UNHELD unchanged over 200 rounds in a unit (+398 before, MEASURED 2026-12-05)"
    (is (= u0 u1))))

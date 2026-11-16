;; vs-test-timeout: 300
;; scope_keep_block_mixed_slot_test.vs — b1 PLANS.md Unit 1 validation, "mixed keep-block slot" (Area 2 Option C ∪ T2:
;; the handover's detach takes over a keep's count; written 2026-11-05, not run).
;;
;; A scope keeps values in two places (tally.vs, D7-32): its FIRST keep inline in its frame, a second distinct one
;; promoting to a keep block; a loop's carry scope keeps each carried local at its fixed slot j of a keep block
;; (tally_keep_set → tl_scope_keepblk, r.cy — scope_per_form_test.vs's D7-32 note: "a loop's carry scope … takes a keep
;; block on every kernel"). The handover's detach takes over the count of the keep that names v. A MIXED keep block holds
;; slots of both kinds: carried locals at their j, and a plain keep (a deref's) beside them. The detach must take the
;; right slot's count and leave the others to the toss: the returned value whole, the others released.
;;
;; What .vs can build (read, not run): a fn-level recur's carry scope IS the fn body's own scope (jit_wasm.vs, L24 K7:
;; "a fn-level recur's carry scope is the fn body's own scope (depth 0)"), so a deref in that body's leaf keeps into the
;; same keep block the carried arguments occupy. An explicit loop's carry scope with two carried locals, its leaf
;; answering one of them, is the carry-slot-only case. Promotion of a SECOND distinct plain keep is not buildable from .vs
;; (scope_per_form_test.vs: "two derefs in one let keep in two scopes"); it is kernel_scope_spike.py KS11's.
;;
;; Run: vs test scope_keep_block_mixed_slot
(ns scope-keep-block-mixed-slot-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live [] (reduce + (:live (m/classes))))

(defn- settle! []
  (dotimes [_ 4] (vs.core/rt-epoch-inc))
  (dotimes [_ 3] (vs.core/rt-sweep)))

(defn- churn [] (loop [i 0 acc 0] (if (< i 40) (recur (inc i) (+ acc (count (vec (range 100))))) acc)))

(def ^:private da (atom nil))

;; fn-level recur: a and b carried in the fn body's keep block; the leaf answers a carried slot (:a / :b) or the value a
;; deref kept into that same block (:d)
(defn- mixed [n a b which]
  (if (< n 1)
    (case which :a a :b b :d @da)
    (recur (dec n) (conj a n) (assoc b n (* 10 n)) which)))

;; an explicit loop with two carried locals; the leaf answers one of them
(defn- carried [n which]
  (loop [i 0 a [] b {}]
    (if (< i n)
      (recur (inc i) (conj a i) (assoc b i (* 10 i)))
      (if (= which :a) a b))))

(deftest a-the-detached-slot-is-the-right-one
  (testing "the fn-level carry's slot a, answered: whole after churn and flushes, a live block"
    (reset! da {:d 1})
    (let [v (mixed 40 [] {} :a)]
      (churn) (settle!) (churn) (settle!)
      (is (= 40 (count v)))
      (is (= 1 (nth v 39)))
      (is (= 40 (nth v 0)))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr v))))))
  (testing "slot b answered"
    (let [v (mixed 40 [] {} :b)]
      (churn) (settle!)
      (is (= 40 (count v)))
      (is (= 400 (get v 40)))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr v))))))
  (testing "the deref's keep answered from a block whose other slots are carried locals; the atom then moves on"
    (reset! da (vec (range 60)))
    (let [v (mixed 40 [] {} :d)]
      (reset! da nil)
      (churn) (settle!) (churn) (settle!)
      (is (= (vec (range 60)) v))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr v))))))
  (testing "an explicit loop's two carried locals, either answered"
    (let [a (carried 50 :a)
          b (carried 50 :b)]
      (churn) (settle!)
      (is (= (vec (range 50)) a))
      (is (= 490 (get b 49)))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr a))))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr b)))))))

(deftest b-the-other-slots-are-released
  (testing "1,000 calls of each shape, answers dropped: fewer than 1,000 live blocks (a slot whose count the detach took
            from the wrong keep would leave the answered value or a carried one behind every call)"
    (reset! da (vec (range 20)))
    (dotimes [_ 20] (count (mixed 10 [] {} :a)))
    (settle!)
    (let [b (live)]
      (dotimes [_ 1000] (count (mixed 10 [] {} :a)))
      (dotimes [_ 1000] (count (mixed 10 [] {} :b)))
      (dotimes [_ 1000] (count (mixed 10 [] {} :d)))
      (dotimes [_ 1000] (count (carried 10 :a)))
      (dotimes [_ 1000] (count (carried 10 :b)))
      (settle!)
      (let [g (- (live) b)]
        (is (< g 1000) (str "live blocks grew by " g))))))

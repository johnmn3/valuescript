;; vs-test-timeout: 300
;; scope_throw_nested_staged_test.vs — b1 PLANS.md Unit 1 validation, "a throw through nested materialized scopes with the
;; stages in use" (written 2026-11-05, not run).
;;
;; "The stages" are Unit 1's per-thread pieces a throw's unwinding passes through (tally.vs): Area 2 D's staged LOG CHUNKS
;; (a chunk given back only on the LOST read loop, after its last entry and its `older` pointer are read; never on the WON
;; splice), Area 2 A's per-toss "this toss parked a block" flag, and the handover's in-flight hold (Area 2 C ∪ T2). A
;; throw skips every r.sc between the thrower and the catching frame; the catching frame's close pops the chain to its
;; parent, tossing each scope the throw left open (tally_scope_toss, L24 K2 — scope_per_form_test.vs R4). So each level
;; below makes its scope MATERIALIZED with a log longer than one chunk (a 300-entry map build: hundreds of noted blocks),
;; a loop carry open around the call (r.cy keep block), a deref keep, and a value that must survive the catch; the throw
;; starts at the bottom and is caught at every depth in turn. Required: the caught data reads whole, values kept above
;; the catch read whole, no trap, and repetition leaves nothing behind.
;;
;; Run: vs test scope_throw_nested_staged
(ns scope-throw-nested-staged-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live [] (reduce + (:live (m/classes))))

(defn- settle! []
  (dotimes [_ 4] (vs.core/rt-epoch-inc))
  (dotimes [_ 3] (vs.core/rt-sweep)))

(defn- build [n s] (reduce (fn [m i] (assoc m i (+ s (* i 10)))) {} (range n)))
(defn- churn [] (loop [i 0 acc 0] (if (< i 40) (recur (inc i) (+ acc (count (build 100 i)))) acc)))

(def ^:private da (atom (vec (range 32))))

;; depth d: a materialized scope (a 300-entry build), a deref keep, a loop carry open around the call below; at 0 the
;; throw, its data naming this level's build; the frame at depth k catches and answers [its own build's entry, the
;; caught build's entry, the deref'd vector's count]; every other level re-throws
(defn- deep [d k]
  (let [m (build 300 d)
        x @da]
    (if (= d 0)
      (throw (ex-info "bottom" {:m m :x x}))
      (loop [j 0 acc []]
        (if (< j 1)
          (recur (inc j)
                 (conj acc (try (deep (dec d) k)
                                (catch Exception e
                                  (if (= d k)
                                    [(get m 299) (get (:m (ex-data e)) 299) (count (:x (ex-data e))) (count x)]
                                    (throw e))))))
          (nth acc 0))))))

(defn- every-depth []
  (loop [k 1 out []] (if (<= k 8) (recur (inc k) (conj out (deep 8 k))) out)))

(def ^:private expect (mapv (fn [k] [(+ k 2990) 2990 32 32]) (range 1 9)))

(deftest a-the-caught-values-read-whole
  (testing "caught at depth 1..8: the catching level's own build, the thrower's build and the deref'd vector read whole"
    (let [rs (every-depth)]
      (churn) (settle!)
      (is (= expect rs))))
  (testing "a value built above the catch, kept across the throw's unwinding, reads whole after churn and flushes"
    (let [keep (build 200 1)
          r (deep 8 4)]
      (churn) (settle!) (churn) (settle!)
      (is (= [2994 2990 32 32] r))
      (is (= 1991 (get keep 199)))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr keep)))))))

(deftest b-the-atom-moving-on-under-the-unwinding
  (testing "the deref'd vector, handed to the thrower's ex-data, survives the atom being reset before the catch reads it"
    (let [r (try (let [x @da] (reset! da [:other]) (throw (ex-info "after reset" {:x x})))
                 (catch Exception e (:x (ex-data e))))]
      (churn) (settle!)
      (is (= (vec (range 32)) r))
      (reset! da (vec (range 32))))))

(deftest c-repetition-leaves-nothing-behind
  (testing "20 rounds of eight throws (each through up to eight materialized scopes): fewer than 1,000 live blocks left,
            no trap"
    (every-depth)
    (settle!)
    (let [b (live)
          n (loop [i 0 n 0] (if (< i 20) (recur (inc i) (+ n (count (every-depth)))) n))]
      (settle!)
      (is (= 160 n))
      (let [g (- (live) b)]
        (is (< g 1000) (str "live blocks grew by " g))))))

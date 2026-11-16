;; vs-test-timeout: 300
;; scope_handover_return_chain_test.vs — b1 PLANS.md Unit 1 validation, "handover return chain" (Area 2 Option C merged
;; with tally T2: the close hands its hold to the parent's keep; written 2026-11-05, not run).
;;
;; Today tally.vs tally_scope_close holds v, tosses, keeps v into the parent (tally_scope_keep → tl_keep_in, its own
;; hold) and drops its first hold: +1, +1, −1 a close. The handover (tl_keep_in_owned) records the close's hold as the
;; parent's keep instead; every early return of tl_keep_in_owned answers 0 and the caller drops; the DETACH case — the
;; closing scope itself keeps v (a deref keeps what it hands out in its own scope: program_runtime.vs kderef, tally.vs
;; tally_deref) — takes that keep's count over as the in-flight hold. The counts at the end must equal today's, and no
;; instant may hold fewer, so these rows check, through a chain of returns, that:
;;   - a value returned through many closes reads whole after churn and flushes and is a live block (no close gave back a
;;     count it did not take);
;;   - a value handed out by a DEREF and returned through the chain survives the atom moving on (the detach keeps a count:
;;     the slot's hold is gone, only the scopes' keeps hold it);
;;   - the same value returned twice in a row from one scope (the inline duplicate / newest-slot duplicate early returns)
;;     and a value that is a scalar (tl_keep_skip) answer correctly;
;;   - repeating the chain leaves nothing behind (no close kept a count twice).
;; The refused-hold fallback (h = 0) is kernel-direct only: vs/wasm-threads/tests/kernel_direct_refused_hold.py h3.
;;
;; Run: vs test scope_handover_return_chain
(ns scope-handover-return-chain-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live [] (reduce + (:live (m/classes))))

(defn- settle! []
  (dotimes [_ 4] (vs.core/rt-epoch-inc))
  (dotimes [_ 3] (vs.core/rt-sweep)))

(defn- build [n s] (reduce (fn [m i] (assoc m i (+ s (* i 10)))) {} (range n)))
(defn- churn [] (loop [i 0 acc 0] (if (< i 40) (recur (inc i) (+ acc (count (build 100 i)))) acc)))

;; ── a chain of eight closes, each a let answering its own local ──────────────────────────────────────────────────────
(defn- leaf [s] (let [m (build 40 s)] m))
(defn- c1 [s] (let [v (leaf s)] v))
(defn- c2 [s] (let [v (c1 s)] v))
(defn- c3 [s] (let [v (c2 s) w v] w))
(defn- c4 [s] (let [v (c3 s)] (let [u v] u)))
(defn- c5 [s] (let [v (c4 s)] (if (map? v) v (throw (ex-info "never" {})))))
(defn- c6 [s] (let [v (c5 s)] (do (count v) v)))
(defn- c7 [s] (let [v (c6 s)] v))
(defn- chain [s] (let [v (c7 s)] v))

;; ── a deref at the bottom: the closing scope itself keeps what it hands out (the detach case) ─────────────────────────
(def ^:private da (atom nil))
(defn- d0 [] (let [x @da] x))
(defn- d1 [] (let [x (d0)] x))
(defn- d2 [] (let [x (d1)] (let [y x] y)))
(defn- dchain [] (let [x (d2)] x))
;; a deref answered straight from the scope that kept it, twice (the same value kept twice: a duplicate keep)
(defn- dtwice [] (let [x @da y @da] (if (identical? x y) y x)))

;; ── scalars and cached values through the chain (tl_keep_skip's early answer) ─────────────────────────────────────────
(defn- s1 [i] (let [v (+ i 1)] v))
(defn- s2 [i] (let [v (s1 i)] (let [w v] w)))
(defn- k1 [] (let [v :kw] v))
(defn- k2 [] (let [v (k1)] v))

(deftest a-a-value-returned-through-eight-closes-is-whole
  (testing "the chain's answer reads whole after churn and two flushes and is a live block"
    (let [v (chain 7)]
      (churn) (settle!) (churn) (settle!)
      (is (= 40 (count v)))
      (is (= (+ 7 390) (get v 39)))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr v))) "the returned map's root is a live block"))))

(deftest b-a-dereffed-value-survives-the-atom-moving-on
  (testing "a value handed out by a deref and returned through four closes; the atom is reset (the slot lets it go): the
            answer stays whole — only the scopes' keeps hold it"
    (reset! da (build 50 3))
    (let [v (dchain)]
      (reset! da (build 50 9))
      (churn) (settle!) (churn) (settle!)
      (is (= 50 (count v)))
      (is (= (+ 3 490) (get v 49)))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr v))))))
  (testing "the same value kept twice in one scope, answered, the atom reset"
    (reset! da (build 30 5))
    (let [v (dtwice)]
      (reset! da nil)
      (churn) (settle!)
      (is (= (+ 5 290) (get v 29)))
      (is (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr v)))))))

(deftest c-scalars-and-cached-values-through-the-chain
  (testing "a number and a keyword answered through nested closes"
    (is (= 6 (s2 5)))
    (is (= 1000001 (s2 1000000)))
    (is (= :kw (k2)))))

(deftest d-the-chain-leaves-nothing-behind
  (testing "1,000 chains (eight closes each) and 1,000 deref chains, their answers dropped: fewer than 1,000 live blocks"
    (dotimes [i 20] (count (chain i)))
    (settle!)
    (let [b (live)]
      (dotimes [i 1000] (count (chain (mod i 100))))
      (reset! da (build 20 1))
      (dotimes [i 1000] (count (dchain)))
      (reset! da nil)
      (settle!)
      (let [g (- (live) b)]
        (is (< g 1000) (str "live blocks grew by " g))))))

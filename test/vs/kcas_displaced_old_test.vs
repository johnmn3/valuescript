;; vs-test-timeout: 300
;; kcas_displaced_old_test.vs — b1 PLANS.md "Correctness findings" 1 (2026-11-05, from reading; not run when written):
;; kcas DROPS THE CALLER'S EXPECTED `old`, NOT THE VALUE THE CAS DISPLACED.
;;
;; The code read: program_runtime.vs kcas (`(wasm/if r (wasm/drop (kernel/tally_drop old)) …)`) drops the block the caller
;; passed as `old`; atom.vs atom_cas commits when the atom's current slot and the expected slot have the same DIGEST band
;; (extcid_digest_equal, the content commitment) — "an equal-but-rebuilt root … is the same root to CAS". So when the atom
;; holds a block Y that is content-equal to, but not, the caller's `old` X, the CAS wins, Y is overwritten and keeps the
;; slot's hold forever (a leak), and X loses a hold it no longer had from the slot (a count taken twice: a premature free
;; of a value the caller still reads).
;;
;; Every caller passes as `old` the block it PEEKED (core.vs prog-h-state-cas-once: `(rt-atom-peek a)` then
;; `js/kr.runtime_cas_BANG a cur new`, the row the link binds to kcas — program_runtime.vs's ["u.f3"
;; "js/kr.runtime_cas_BANG" "kcas"] row), so a single thread reaches the defect only when the atom is written between that
;; peek and the CAS with a content-equal value. Two program-level windows do that on one thread:
;;   - compare-and-set! runs the atom's VALIDATOR between its peek and its CAS (prog-h-state-cas-once);
;;   - swap! runs its FN between its peek and its CAS (prog-h-state-swap-loop!; kcas's own note: "one thread loses a CAS
;;     only to a write from inside its own swap fn").
;; A validator / swap fn that reset!s the atom to a fresh, content-equal copy of what it holds opens the window. The mesh
;; makes the same window with a second writer (not needed here).
;;
;; The fix the plan names: drop the inner offset of the slot the CAS actually overwrote (kcas reads it from the
;; expected-slot copy atom_cas compared, as kwrite reads e+16), not the caller's `old`.
;;
;; Reading (rule 8: "verified here" = nothing; every claim above is from the source). Run: vs test kcas_displaced_old
(ns kcas-displaced-old-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- live [] (reduce + (:live (m/classes))))

;; the epoch moved past every parked block and the zero queue flushed (srcloc_leak_test.vs's settle)
(defn- settle! []
  (dotimes [_ 4] (vs.core/rt-epoch-inc))
  (dotimes [_ 3] (vs.core/rt-sweep)))

;; allocation pressure that reuses freed blocks of the small classes a 2-element vector takes
(defn- churn []
  (loop [i 0 acc 0] (if (< i 400) (recur (inc i) (+ acc (count (vector i (inc i) (+ i 2))))) acc)))

;; ── the validator window: ONE shared atom (its own lifetime is the run's, so only the displaced values move the count) ──
;; While `cas-arm` holds [mode i], the validator disarms itself and reset!s the atom to a FRESH vector: content-equal to the
;; value the round stored ([i (inc i)], mode :equal) or not ([i (+ i 2)], mode :differ, the control).
(def ^:private cas-a (atom [0 1]))
(def ^:private cas-arm (atom nil))
(set-validator! cas-a
                (fn [_]
                  (let [m @cas-arm]
                    (when m
                      (reset! cas-arm nil)
                      (let [i (nth m 1)]
                        (reset! cas-a (if (= :equal (nth m 0)) (vector i (inc i)) (vector i (+ i 2)))))))
                  true))

;; one round: x stored, the arm set, compare-and-set! from x. Answers [won? x]
(defn- cas-round [mode i]
  (let [x (vector i (inc i))]
    (reset! cas-a x)
    (reset! cas-arm [mode i])
    [(compare-and-set! cas-a x [:z]) x]))

(defn- cas-rounds [mode n]
  (loop [i 0] (when (< i n) (cas-round mode (mod i 1000)) (recur (inc i)))))

;; ── the swap-fn window: ONE shared atom; while `sw-arm` is true, the swap fn disarms and reset!s the atom to a fresh copy
;; of the value it was handed (mode :equal) or to a different one (mode :differ), then answers (conj v 9) ──────────────
(def ^:private sw-a (atom [0 1]))
(def ^:private sw-arm (atom nil))
(def ^:private sw-runs (atom 0))
(defn- sw-f [v]
  (swap! sw-runs inc)
  (let [m @sw-arm]
    (when m
      (reset! sw-arm nil)
      (reset! sw-a (if (= m :equal) (vector (nth v 0) (nth v 1)) (vector (nth v 0) (+ 2 (nth v 0)))))))
  (conj v 9))

(defn- sw-round [mode i]
  (let [x (vector i (inc i))]
    ;; the run counter restarts each round, so it stays in the constant table (0..4095). MEASURED 2026-12-06 (kland pair,
    ;; kcas_probe7): counting up, it passed 4096 in the fourth row, and every value of 4096..65535 is boxed ONCE into
    ;; program_runtime.vs's wide table ($bc_wide, permanent by design, at most 62,464 boxes a run) — live grew 2,007
    ;; class-3 blocks over 2,000 rounds counting from 4096 and from 10000, 7 over the same 2,000 rounds again, 7 from 0
    ;; and from 70000 (past the table): the row's red 4,005 was the table filling, two values a round, not a displaced value
    (reset! sw-runs 0)
    (reset! sw-a x)
    (reset! sw-arm mode)
    [(swap! sw-a sw-f) x]))

(defn- sw-rounds [mode n]
  (loop [i 0] (when (< i n) (sw-round mode (mod i 1000)) (recur (inc i)))))

;; live-block growth over n rounds of f in `mode`, after a warm-up and with the queue flushed on both sides
(defn- growth [f mode n]
  (f mode 50)
  (settle!)
  (let [b (live)]
    (f mode n)
    (settle!)
    (- (live) b)))

(deftest a-the-displaced-value-is-released
  (testing "control (compare-and-set!): the validator writes a DIFFERENT value, the CAS loses, nothing is left behind"
    (let [g (growth cas-rounds :differ 2000)]
      (is (< g 500) (str "live blocks grew by " g " over 2,000 rounds"))))
  (testing "compare-and-set!: the validator writes a content-EQUAL fresh value between the peek and the CAS; whatever the
            CAS answers, the value it displaced is released (the bug: kcas drops the caller's x, the validator's vector keeps
            the slot's hold — at least one vector, root + tail, per round)"
    (let [g (growth cas-rounds :equal 2000)]
      (is (< g 500) (str "live blocks grew by " g " over 2,000 rounds"))))
  (testing "control (swap!): the swap fn writes a DIFFERENT value, the CAS loses and retries, nothing is left behind"
    (let [g (growth sw-rounds :differ 2000)]
      (is (< g 500) (str "live blocks grew by " g " over 2,000 rounds"))))
  (testing "swap!: the swap fn writes a content-EQUAL fresh value between the peek and the CAS; the displaced value is released"
    (let [g (growth sw-rounds :equal 2000)]
      (is (< g 500) (str "live blocks grew by " g " over 2,000 rounds")))))

(deftest b-the-caller-s-expected-value-is-not-freed-under-it
  (testing "x — the round's own local, the CAS's expected value — reads whole after the CAS, churn and two flushes: kcas's
            drop of x (a hold the slot already gave back at the validator's reset!) must not free it under its reader"
    (let [bad (loop [i 0 bad 0]
                (if (< i 50)
                  (let [[_ x] (cas-round :equal (+ 100 i))]
                    (churn) (settle!) (churn) (settle!)
                    (recur (inc i)
                           (if (and (= [(+ 100 i) (+ 101 i)] x) (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr x))))
                             bad
                             (inc bad))))
                  bad))]
      (is (= 0 bad) (str bad " of 50 expected values read freed or changed"))))
  (testing "the same through swap!'s window"
    (let [bad (loop [i 0 bad 0]
                (if (< i 50)
                  (let [[r x] (sw-round :equal (+ 200 i))]
                    (churn) (settle!) (churn) (settle!)
                    (recur (inc i)
                           (if (and (= [(+ 200 i) (+ 201 i)] x) (= [(+ 200 i) (+ 201 i) 9] r)
                                    (= 0 (vs.core/rt-kstat-block-free (vs.core/rt-addr x))))
                             bad
                             (inc bad))))
                  bad))]
      (is (= 0 bad) (str bad " of 50 values read freed or changed")))))

;; NOT the memory finding, and NOT fixed by the plan's fix (which keeps the content compare and corrects the drop): the
;; observable answer of the same window against Clojure's contract — compare-and-set! sets "if and only if the current
;; value of the atom is IDENTICAL to oldval" (clojure.core/compare-and-set! docstring, core.vs's own doc row), and core.vs
;; prog-h-state-cas-once's comment says the same of this exact case: "a validator that writes the atom during validation
;; moves the version, the CAS loses, and the answer is false with the validator's write standing". A content-compare CAS
;; answers true and installs [:z]. Kept apart so the memory deftests above stay the finding's pin.
(deftest c-clojure-identity-contract-of-the-same-window
  (testing "compare-and-set! after the validator's content-equal write: false, the validator's write standing"
    (let [[r x] (cas-round :equal 7)]
      (is (= false r))
      (is (= [7 8] @cas-a))
      (is (= [7 8] x))))
  (testing "swap! whose fn writes a content-equal value: the CAS loses, f runs again (Clojure's Atom.swap retry)"
    (reset! sw-runs 0)
    (let [[r _] (sw-round :equal 9)]
      (is (= [9 10 9] r))
      (is (= [9 10 9] @sw-a))
      (is (= 2 @sw-runs) (str "the swap fn ran " @sw-runs " times")))))

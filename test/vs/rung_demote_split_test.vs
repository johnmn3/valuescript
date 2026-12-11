;; rung_demote_split_test.vs — U2.2, F3e's IR half (L-PORTPASS: uq_root, the unique-slot pre-pass in
;; vs/src/vs/kernel/wasm/program_runtime.vs) with L-EMIT (the emitter's undemote, jit_wasm.vs
;; w5-rung-undemote?). PLAN §L-EMIT done-when: this file + rung_undemote_test stay green.
;; rung_undemote_test.vs (Unit 1) pins the EMITTER half: the rung body types its own let/loop locals
;; without the demotion the boxed body needed, when one slot is shared by two bindings the analyzer
;; left merged. THIS file pins the IR half: uq_root walks each def after the inliner and renames a
;; binding whose slot its frame already bound to a FRESH slot (from $sv_fresh), threading lexical
;; scope by value (env) and the frame's ever-bound set (taken, seeded per IRFn with its params and
;; selfSlot; captures rewritten by the outer env before the frame switch). After the pass, no slot
;; carries two live bindings, so the emitter's demote/share decisions see the split frame directly.
;; THE SHAPES: one frame, several bindings the analyzer numbered onto ONE slot — sibling let arms
;; (Unit 1's shape), sequential lets in one body, a let's binding shadowed inside its own body, a
;; loop binding reused across arms, and a closure capturing the FIRST binding while a second binding
;; of the same slot is live. Every frame is written twice: SHARED (the analyzer's merged numbering,
;; as rung_undemote_test writes it) and SPLIT (the bindings given distinct names by hand, so the
;; analyzer numbers them apart from the start). The two must answer identically — value AND printed
;; type — on every pair; on the probe pair the shared frame additionally passes through uq_root, and
;; a rename that leaks across a scope edge, misses a capture, or renames a use to the wrong binding
;; shows up here as a wrong answer.
;; THE SITES SIT IN TOP-LEVEL DEFNS, not inside `is`: the passes walk compiled defns.
(ns rung-demote-split-test
  (:require [clojure.test :refer [deftest is testing]]))

;; ── sibling let arms sharing one slot (Unit 1's shape, rung_undemote_test.vs) ───────────────────────
(defn shared [p n]
  (loop [i 0 cpk 0 acc 0]
    (if (< i n)
      (if (even? i)
        (let [rk (unchecked-subtract p cpk)]
          (recur (inc i) (inc cpk) (+ acc rk)))
        (let [t (* i 3)]
          (recur (inc i) cpk (+ acc t))))
      acc)))
(defn split [p n]
  (loop [i 0 cpk 0 acc 0]
    (if (< i n)
      (let [rk (unchecked-subtract p cpk)
            t (* i 3)]
        (if (even? i)
          (recur (inc i) (inc cpk) (+ acc rk))
          (recur (inc i) cpk (+ acc t))))
      acc)))
(defn shared-promote [p n]
  (loop [i 0 cpk 0 acc 0]
    (if (< i n)
      (if (even? i)
        (let [rk (unchecked-subtract p cpk)]
          (recur (inc i) (inc cpk) (+' acc rk)))
        (let [t (* i 3)]
          (recur (inc i) cpk (+' acc t))))
      acc)))
(defn split-promote [p n]
  (loop [i 0 cpk 0 acc 0]
    (if (< i n)
      (let [rk (unchecked-subtract p cpk)
            t (* i 3)]
        (if (even? i)
          (recur (inc i) (inc cpk) (+' acc rk))
          (recur (inc i) cpk (+' acc t))))
      acc)))

(deftest sibling-arms-split
  (is (= 54 (shared 10 6)) "10 + 3 + 9 + 9 + 8 + 15")
  (doseq [[p n] [[10 0] [10 1] [10 6] [10 7] [-4 9] [0 100]]]
    (is (= (pr-str (split p n)) (pr-str (shared p n))) (pr-str [p n])))
  (is (= 15000000024 (shared 5000000000 6)) "a Long past i32 through the boxed binding")
  (is (= 31.5 (shared 2.5 6)) "a Double through the boxed binding")
  (is (= 39 (shared 5N 6)) "a BigInt through the boxed binding")
  ;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): 3p + 24 past the range wraps, the
  ;; wasm instruction's answer, and throws "long overflow" only under --long-overflow throw. Before: ArithmeticException
  (let [want (if (= :throw (vs.core/long-overflow-mode)) "long overflow" 9223372036854773408)
        omsg (fn [f] (try (f) (catch ArithmeticException e (ex-message e))))]
    (is (= want (omsg #(split 9223372036854775000 6))))
    (is (= want (omsg #(shared 9223372036854775000 6))) "the + answers the same in both"))
  (is (= 27670116110564325024N (shared-promote 9223372036854775000 6)) "+' promotes in both"))

;; ── sequential lets in one body: the second binding must not see the first's slot ───────────────────
(defn seq-shared [p]
  (let [rk (unchecked-subtract p 1)]
    (let [t (* rk 2)]
      (+ rk t))))
(defn seq-split [p]
  (let [a (unchecked-subtract p 1)
        b (* a 2)]
    (+ a b)))

(deftest sequential-lets-split
  (doseq [p [10 5000000000 2.5 5N -7]]
    (is (= (pr-str (seq-split p)) (pr-str (seq-shared p))) (pr-str p)))
  (is (= 27 (seq-shared 10)) "9 + 18"))

;; ── a binding shadowed inside its own body: uses inside read the inner, uses after read the outer ──
(defn shadow-shared [p]
  (let [rk (unchecked-subtract p 2)]
    (+ rk (let [t (* rk 10)] t) rk)))
(defn shadow-split [p]
  (let [a (unchecked-subtract p 2)
        b (* a 10)]
    (+ a b a)))

(deftest shadowed-binding-split
  (doseq [p [12 5000000002 3.5 7N]]
    (is (= (pr-str (shadow-split p)) (pr-str (shadow-shared p))) (pr-str p)))
  (is (= 120 (shadow-shared 12)) "10 + 100 + 10: the outer binding is read again after the inner let's body"))

;; ── a closure capturing the first binding while the second is live (uq_closedover's row) ────────────
(defn cap-shared [p]
  (let [rk (unchecked-subtract p 3)
        f (fn [] rk)]
    (let [t (* rk 100)]
      (+ (f) t))))
(defn cap-split [p]
  (let [a (unchecked-subtract p 3)
        f (fn [] a)
        b (* a 100)]
    (+ (f) b)))

(deftest capture-split
  (doseq [p [13 5000000003 4.5 9N]]
    (is (= (pr-str (cap-split p)) (pr-str (cap-shared p))) (pr-str p)))
  (is (= 1010 (cap-shared 13)) "the capture reads the FIRST binding (10), never the second (1000)"))

;; ── a loop whose arms bind the same name at different types ─────────────────────────────────────────
(defn loop-shared [n]
  (loop [i 0 acc 0]
    (if (< i n)
      (if (even? i)
        (let [v (unchecked-subtract 100 i)] (recur (inc i) (+ acc v)))
        (let [v (* i 1.5)] (recur (inc i) (+ acc v))))
      acc)))
(defn loop-split [n]
  (loop [i 0 acc 0]
    (if (< i n)
      (let [a (unchecked-subtract 100 i)
            b (* i 1.5)]
        (if (even? i)
          (recur (inc i) (+ acc a))
          (recur (inc i) (+ acc b))))
      acc)))

(deftest loop-arms-split
  (doseq [n [0 1 2 7 40]]
    (is (= (pr-str (loop-split n)) (pr-str (loop-shared n))) (str "n=" n)))
  (is (= 204.0 (loop-shared 4)) "i=0: 100, i=1: 1.5, i=2: 98, i=3: 4.5 — the mixed-type arms sum as the split frame's"))

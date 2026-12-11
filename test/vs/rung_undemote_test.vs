;; rung_undemote_test.vs — c-speed Unit 1, F3e's emitter half (jit_wasm.vs w5-rung-undemote? / w5-demote-type / w5-guard-try, the
;; undemote key -7045; both emitters read it under (w5-guard-on env)). The rung body types its own let / loop locals without the
;; demotions the BOXED body needed, when that typing needs none of its own. The shape is u0 RESULT (b)'s, from bench_mmap.vs:103:
;; one arm binds `rk (unchecked-subtract <param-fed> cpk)` — boxed in the boxed body, because its operand comes from a parameter —
;; and a sibling arm binds a long `t` that reuses rk's slot. The boxed body demotes that slot; the rung body must not inherit the
;; demotion, and must still answer as the same frame does with the slot split by hand (both bindings live at once, so the
;; analyzer gives them two slots). Every answer here is compared with the split frame's, and the shared frame's own value is
;; pinned where it is small enough to state: Long, Double, BigInt, a sum past Long/MAX_VALUE that throws, and one that promotes.
;; Unit 1 pins this rule here because it ships on by default (VS_F3e unset); PLAN.md's rung_demote_split_test is Unit 2's,
;; for the IR's unique-slot pass.
(ns rung-undemote-test
  (:require [clojure.test :refer [deftest is testing]]))

;; the shared slot: rk (fed from the parameter p) and t (a long from the loop counter) are bound in sibling arms
(defn shared [p n]
  (loop [i 0 cpk 0 acc 0]
    (if (< i n)
      (if (even? i)
        (let [rk (unchecked-subtract p cpk)]
          (recur (inc i) (inc cpk) (+ acc rk)))
        (let [t (* i 3)]
          (recur (inc i) cpk (+ acc t))))
      acc)))
;; the same frame with the slot split by hand: rk and t live at once, so each has its own slot
(defn split [p n]
  (loop [i 0 cpk 0 acc 0]
    (if (< i n)
      (let [rk (unchecked-subtract p cpk)
            t (* i 3)]
        (if (even? i)
          (recur (inc i) (inc cpk) (+ acc rk))
          (recur (inc i) cpk (+ acc t))))
      acc)))
;; the promoting sum: the same two frames with +' (a sum past Long/MAX_VALUE becomes a BigInt)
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

(deftest a-shared-slot-answers-as-the-split-frame
  (testing "a Long: 10 + 3 + 9 + 9 + 8 + 15"
    (is (= 54 (shared 10 6)))
    (is (= (pr-str (split 10 6)) (pr-str (shared 10 6)))))
  (testing "no iteration, one iteration, an odd count"
    (doseq [[p n] [[10 0] [10 1] [10 7] [-4 9] [0 100]]]
      (is (= (pr-str (split p n)) (pr-str (shared p n))) (pr-str [p n]))))
  (testing "a Long past i32 through the boxed binding"
    (is (= (pr-str (split 5000000000 6)) (pr-str (shared 5000000000 6))))
    (is (= 15000000024 (shared 5000000000 6)) "3p - 0 - 1 - 2 + 3 + 9 + 15"))
  (testing "a Double through the boxed binding"
    (is (= (pr-str (split 2.5 6)) (pr-str (shared 2.5 6))))
    (is (= 31.5 (shared 2.5 6)) "2.5 + 1.5 + 0.5 + 27"))
  (testing "a BigInt through the boxed binding"
    (is (= (pr-str (split 5N 6)) (pr-str (shared 5N 6))))
    (is (= 39 (shared 5N 6)) "5 + 4 + 3 + 27")))

;; type-system unit N (docs/type-system/UN-one-number-system.md §2.1 D1, §2.4a; John's ruling, 2026-12-11): 3p + 24 past the range wraps, the
;; wasm instruction's answer, and throws "long overflow" only under --long-overflow throw. Before: ArithmeticException
(deftest past-long-max-the-shared-slot-answers-or-promotes-as-the-split-frame
  (testing "the + answers the same in both: wrapped, or the throw under :throw"
    (let [want (if (= :throw (vs.core/long-overflow-mode)) "long overflow" 9223372036854773408)
          omsg (fn [f] (try (f) (catch ArithmeticException e (ex-message e))))]
      (is (= want (omsg #(split 9223372036854775000 6))))
      (is (= want (omsg #(shared 9223372036854775000 6))))))
  (testing "+' promotes in both, to the same BigInt"
    (is (= (pr-str (split-promote 9223372036854775000 6)) (pr-str (shared-promote 9223372036854775000 6))))
    (is (= 27670116110564325024N (shared-promote 9223372036854775000 6)) "3p - 3 + 27")))

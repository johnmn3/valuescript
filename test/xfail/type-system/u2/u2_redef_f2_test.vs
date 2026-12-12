;; gaps: TS-U2.9
;; D10-19 F2 (docs/type-system/PLAN.md §9 item 5, a prerequisite of unit 2's step 4; carried by unit 2, out/u2.md
;; 2026-12-12 12:15 AM ET): a redefinition reaches every caller at every arity. For each of 3 to 8 params: a plain
;; callee defined twice, a ^:redef callee defined twice, with-redefs and alter-var-root on a ^:redef callee, each read
;; by a caller compiled before the change. Values are captured at top level in the order the forms run, as
;; redef_test.vs does. Clojure's answers.
;; MEASURED 2026-12-12 12:30-12:45 AM ET (main 1a649fd6b56, pair 95a011effe3a3f6b): defined twice answers right at 3-7
;; and wrong at 8, under both bin/vs run and bin/vs test (plain: [8 8], the new body never reached; ^:redef: [8000 8000],
;; the new body answered before it was defined); with-redefs right at 3-8; alter-var-root right at 3-8 under bin/vs test,
;; wrong at every arity under bin/vs run ([n n]). bin/vs test: 2 deftests pass, 2 fail (the two defined-twice rows).
(ns u2-redef-f2-test
  (:require [clojure.test :refer [deftest is]]))

;; ── 3 params
(defn q3 [a b c] (+ a b c))
(defn cq3 [] (q3 1 1 1))
(def qb3 (cq3))
(defn q3 [a b c] 3000)
(def qa3 (cq3))
(defn ^:redef d3 [a b c] (+ a b c))
(defn cd3 [] (d3 1 1 1))
(def db3 (cd3))
(defn ^:redef d3 [a b c] 3000)
(def da3 (cd3))
(defn ^:redef w3 [a b c] (+ a b c))
(defn cw3 [] (w3 1 1 1))
(def wi3 (with-redefs [w3 (fn [a b c] -3)] (cw3)))
(def wo3 (cw3))
(defn ^:redef a3 [a b c] (+ a b c))
(defn ca3 [] (a3 1 1 1))
(def ab3 (ca3))
(alter-var-root (var a3) (fn [_] (fn [a b c] 300)))
(def aa3 (ca3))

;; ── 4 params
(defn q4 [a b c d] (+ a b c d))
(defn cq4 [] (q4 1 1 1 1))
(def qb4 (cq4))
(defn q4 [a b c d] 4000)
(def qa4 (cq4))
(defn ^:redef d4 [a b c d] (+ a b c d))
(defn cd4 [] (d4 1 1 1 1))
(def db4 (cd4))
(defn ^:redef d4 [a b c d] 4000)
(def da4 (cd4))
(defn ^:redef w4 [a b c d] (+ a b c d))
(defn cw4 [] (w4 1 1 1 1))
(def wi4 (with-redefs [w4 (fn [a b c d] -4)] (cw4)))
(def wo4 (cw4))
(defn ^:redef a4 [a b c d] (+ a b c d))
(defn ca4 [] (a4 1 1 1 1))
(def ab4 (ca4))
(alter-var-root (var a4) (fn [_] (fn [a b c d] 400)))
(def aa4 (ca4))

;; ── 5 params
(defn q5 [a b c d e] (+ a b c d e))
(defn cq5 [] (q5 1 1 1 1 1))
(def qb5 (cq5))
(defn q5 [a b c d e] 5000)
(def qa5 (cq5))
(defn ^:redef d5 [a b c d e] (+ a b c d e))
(defn cd5 [] (d5 1 1 1 1 1))
(def db5 (cd5))
(defn ^:redef d5 [a b c d e] 5000)
(def da5 (cd5))
(defn ^:redef w5 [a b c d e] (+ a b c d e))
(defn cw5 [] (w5 1 1 1 1 1))
(def wi5 (with-redefs [w5 (fn [a b c d e] -5)] (cw5)))
(def wo5 (cw5))
(defn ^:redef a5 [a b c d e] (+ a b c d e))
(defn ca5 [] (a5 1 1 1 1 1))
(def ab5 (ca5))
(alter-var-root (var a5) (fn [_] (fn [a b c d e] 500)))
(def aa5 (ca5))

;; ── 6 params
(defn q6 [a b c d e f] (+ a b c d e f))
(defn cq6 [] (q6 1 1 1 1 1 1))
(def qb6 (cq6))
(defn q6 [a b c d e f] 6000)
(def qa6 (cq6))
(defn ^:redef d6 [a b c d e f] (+ a b c d e f))
(defn cd6 [] (d6 1 1 1 1 1 1))
(def db6 (cd6))
(defn ^:redef d6 [a b c d e f] 6000)
(def da6 (cd6))
(defn ^:redef w6 [a b c d e f] (+ a b c d e f))
(defn cw6 [] (w6 1 1 1 1 1 1))
(def wi6 (with-redefs [w6 (fn [a b c d e f] -6)] (cw6)))
(def wo6 (cw6))
(defn ^:redef a6 [a b c d e f] (+ a b c d e f))
(defn ca6 [] (a6 1 1 1 1 1 1))
(def ab6 (ca6))
(alter-var-root (var a6) (fn [_] (fn [a b c d e f] 600)))
(def aa6 (ca6))

;; ── 7 params
(defn q7 [a b c d e f g] (+ a b c d e f g))
(defn cq7 [] (q7 1 1 1 1 1 1 1))
(def qb7 (cq7))
(defn q7 [a b c d e f g] 7000)
(def qa7 (cq7))
(defn ^:redef d7 [a b c d e f g] (+ a b c d e f g))
(defn cd7 [] (d7 1 1 1 1 1 1 1))
(def db7 (cd7))
(defn ^:redef d7 [a b c d e f g] 7000)
(def da7 (cd7))
(defn ^:redef w7 [a b c d e f g] (+ a b c d e f g))
(defn cw7 [] (w7 1 1 1 1 1 1 1))
(def wi7 (with-redefs [w7 (fn [a b c d e f g] -7)] (cw7)))
(def wo7 (cw7))
(defn ^:redef a7 [a b c d e f g] (+ a b c d e f g))
(defn ca7 [] (a7 1 1 1 1 1 1 1))
(def ab7 (ca7))
(alter-var-root (var a7) (fn [_] (fn [a b c d e f g] 700)))
(def aa7 (ca7))

;; ── 8 params
(defn q8 [a b c d e f g h] (+ a b c d e f g h))
(defn cq8 [] (q8 1 1 1 1 1 1 1 1))
(def qb8 (cq8))
(defn q8 [a b c d e f g h] 8000)
(def qa8 (cq8))
(defn ^:redef d8 [a b c d e f g h] (+ a b c d e f g h))
(defn cd8 [] (d8 1 1 1 1 1 1 1 1))
(def db8 (cd8))
(defn ^:redef d8 [a b c d e f g h] 8000)
(def da8 (cd8))
(defn ^:redef w8 [a b c d e f g h] (+ a b c d e f g h))
(defn cw8 [] (w8 1 1 1 1 1 1 1 1))
(def wi8 (with-redefs [w8 (fn [a b c d e f g h] -8)] (cw8)))
(def wo8 (cw8))
(defn ^:redef a8 [a b c d e f g h] (+ a b c d e f g h))
(defn ca8 [] (a8 1 1 1 1 1 1 1 1))
(def ab8 (ca8))
(alter-var-root (var a8) (fn [_] (fn [a b c d e f g h] 800)))
(def aa8 (ca8))

(deftest a-plain-callee-defined-twice-at-3-to-8-args
  (is (= [[3 3000] [4 4000] [5 5000] [6 6000] [7 7000] [8 8000]] [[qb3 qa3] [qb4 qa4] [qb5 qa5] [qb6 qa6] [qb7 qa7] [qb8 qa8]])))

(deftest a-redef-callee-defined-twice-at-3-to-8-args
  (is (= [[3 3000] [4 4000] [5 5000] [6 6000] [7 7000] [8 8000]] [[db3 da3] [db4 da4] [db5 da5] [db6 da6] [db7 da7] [db8 da8]])))

(deftest with-redefs-at-3-to-8-args
  (is (= [[-3 3] [-4 4] [-5 5] [-6 6] [-7 7] [-8 8]] [[wi3 wo3] [wi4 wo4] [wi5 wo5] [wi6 wo6] [wi7 wo7] [wi8 wo8]])))

(deftest alter-var-root-at-3-to-8-args
  (is (= [[3 300] [4 400] [5 500] [6 600] [7 700] [8 800]] [[ab3 aa3] [ab4 aa4] [ab5 aa5] [ab6 aa6] [ab7 aa7] [ab8 aa8]])))

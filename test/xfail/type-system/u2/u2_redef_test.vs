;; gaps: TS-U2.6
(ns u2-redef-test
  "Unit 2 of docs/type-system/PLAN.md (docs/type-system/U2-unboxing.md §2.2 (c), PLAN §9 item 5): an instance is retired
   with its definition. A redefinition reaches every caller, and a caller compiled while the callee returned longs
   answers the new definition's Doubles. Three ways a definition changes under a running caller, each with Clojure's
   answer:
   - a name defined twice in one unit: no template and no instance; the later def answers every call that runs after it
     (jit_redef_reads_test.vs, test/xfail/jit-backend/redef_test.vs's JVM-measured rows);
   - with-redefs on a ^:redef callee: never an instance (defvarp, D9-41), the generic entry through the Var;
   - alter-var-root on a plain defn, by (var f) or #'f, in this unit: THE REDEF SCAN (program_runtime.vs $dfs_redefs)
     counts the name, so every call goes through the var as a twice-defined name's, and no typed site forms. From
     another unit the typed member's Var route (§2.2 (c), THE LINK's u.t<k>) is what reads the new value
     (docs/semantics.md §Redefinition names the limit).
   Retirement across builds (the caller's typed-call line and its built/ stamp over the callee's summary) is the records
   check's (docs/procedure.md §1.3), not a VS test.
   Values are captured at top level in the order the forms run and asserted after, as redef_test.vs does.
   Red today, MEASURED on the shipped pair 95a011ef, 2026-12-12 7:32-7:33 AM ET (`bin/vs run` of this file, alone, before
   the #'f rows): 8 passed, 2 failed, both alter-var-root-reaches-the-caller's: a-after is 5050, a Long. The generic path
   links a call of a plain defn directly, so alter-var-root does not reach an already-compiled caller. The producer fix
   is the alter-var-root arm of THE REDEF SCAN (ts/unit-2 c4ead930e), a kernel port edit: these rows stay red until a
   pair carrying it lands. With the #'f rows, MEASURED on 95a011ef 8:04:53-8:06:09 AM ET: 9 passed, 4 failed, q-after
   5050, a Long, as a-after. The other two deftests pass: they pin answers that the typed entry must not break."
  (:require [clojure.test :refer [deftest is]]))

;; ── a name defined twice in one unit
(defn rstep [x k] (if (<= k 0) x (rstep (+ x 1) (dec k))))
(defn rcall [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (rstep i 1))) acc)))
(def r-before (rcall 100))
(defn rstep [x k] (if (<= k 0) (* 1.5 x) (rstep (+ x 1) (dec k))))
(def r-after (rcall 100))
(defn rcall2 [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (rstep i 1))) acc)))
(def r-after2 (rcall2 100))

;; ── with-redefs on a ^:redef callee
(defn ^:redef wstep [x k] (if (<= k 0) x (wstep (+ x 1) (dec k))))
(defn wcall [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (wstep i 1))) acc)))

;; ── alter-var-root on a plain defn
(defn astep [x k] (if (<= k 0) x (astep (+ x 1) (dec k))))
(defn acall [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (astep i 1))) acc)))
(def a-before (acall 100))
(alter-var-root (var astep) (fn [_] (fn [x k] (* 0.5 x))))
(def a-after (acall 100))

;; ── alter-var-root by #'f (the same 2-list as (var f))
(defn qstep [x k] (if (<= k 0) x (qstep (+ x 1) (dec k))))
(defn qcall [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (qstep i 1))) acc)))
(def q-before (qcall 100))
(alter-var-root #'qstep (fn [_] (fn [x k] (* 0.5 x))))
(def q-after (qcall 100))

(deftest a-redefined-callee-retires-its-instance
  (is (= 5050 r-before))
  (is (= 7575.0 r-after))
  (is (= java.lang.Double (class r-after)))
  (is (= 7575.0 r-after2)))

(deftest with-redefs-reaches-a-redef-callee
  (is (= 5050 (wcall 100)))
  (is (= 2475.0 (with-redefs [wstep (fn [x k] (* 0.5 x))] (wcall 100))))
  (is (= 5050 (wcall 100))))

(deftest alter-var-root-reaches-the-caller
  (is (= 5050 a-before))
  (is (= 2475.0 a-after))
  (is (= java.lang.Double (class a-after))))

(deftest alter-var-root-by-var-quote-reaches-the-caller
  (is (= 5050 q-before))
  (is (= 2475.0 q-after))
  (is (= java.lang.Double (class q-after))))

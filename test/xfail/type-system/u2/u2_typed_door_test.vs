;; gaps: TS-U2.15
(ns u2-typed-door-test
  "U2 step 5b, THE TYPED CALL AT A DOOR (docs/type-system/U2-unboxing.md §2.2 (d); C, out/u2.md 7:02 AM ET): a typed
   call that is a door's operand leaves its tag to the door. Tag 0: the scalar raw. Tag 1: the handle through the
   door's own test and slow path. The callee runs once.
   TAG 1 WITHOUT A REDEFINITION (C, out/u2.md 8:07 AM ET): hstep takes a long and answers a Long below 5 and a Double
   from 5 on. It bumps an atom on every call, so its body never walks as a rung long and its instance answers tag 1
   with the handle for every input (U2 §2.2 (c), THE RAW INSTANCE's answer). Each count is the number of times the
   callee ran:
   - hsum-l / hsum-d, (+ acc (hstep i)) in a loop, T1's long and double doors: a Double answer takes the row and the
     loop's bail, a Long answer is read as the long. One call per iteration either way.
   - hlong, (+ 1 (long (hstep x))), F3f's long door outside a loop: the num-long row over the handle.
   THE REDEFINITION ROWS (dstep, made with alter-var-root): generic-path rows, Clojure's answers (C 8:07). This unit's
   alter-var-root sends every dstep call through the var (THE REDEF SCAN, below), so no typed site forms for them. An
   alter-var-root from eval does not move a var the file defined at all (unit 4, 8:03 AM ET,
   docs/receipts/2026-12-12-eval-alter-var-root), so no pin here takes its redefinition from another unit.
   Values are captured at top level, in the order the forms run, and asserted after, as u2_redef_test.vs does.
   What runs today: no call is typed until unit 1's ty-env writer lands (ty-typed-sigs answers []), so these rows run
   the generic path. There a call of a plain defn is linked directly, and alter-var-root does not reach it. MEASURED on
   the shipped pair 95a011ef, 2026-12-12 7:27-7:31 AM ET (`bin/vs test` and `bin/vs run` of this file, alone): 1
   passed (before-the-redefinition), 7 failed, each the old fn's answer and no bump, e.g. d-dbl-sum1 [1 0], d-dbl-long
   [6 0], d-lng-sum3 [6 0].
   The producer fix (C 7:46 AM ET) is the alter-var-root arm of THE REDEF SCAN (program_runtime.vs $dfs_redefs, on
   ts/unit-2), a kernel port edit that waits for the landing after L1. With it, this unit's alter-var-root of dstep
   sends every dstep call through the var, as for a name defined twice: the rows answer Clojure's on the generic
   path. Reasoned from source, not measured: no typed site forms for such a call ($sv_walk turns it into a call on
   the var's value).
   The hstep rows run the generic path today too: no typed site forms until unit 1's ty-env writer lands. So they pin
   Clojure's answers and counts now, and they reach the doors' tag 1 only once hstep's calls are typed. MEASURED on
   95a011ef 8:19:37-8:21:15 AM ET (`bin/vs run`, alone): 8 passed, 7 failed. The seven hstep assertions pass, and the
   seven FAILs are the dstep rows above, unchanged. Whether its
   signature is long-in is unit 1's inference: x is compared with 5 and multiplied by 0.5, and every caller passes a
   long."
  (:require [clojure.test :refer [deftest is]]))

(def bumps (atom 0))

(defn dstep [x k] (if (<= k 0) x (dstep (+ x 1) (dec k))))
(defn dsum [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (dstep i 1))) acc)))
(defn dlong [x] (+ 1 (long (dstep x 1))))
(def d-before [(dsum 10) (dlong 4) (deref bumps)])

;; ── a Double answer: tag 1, a handle no long test takes
(alter-var-root (var dstep) (fn [_] (fn [x k] (swap! bumps inc) (+ x 0.5))))
(def d-dbl-sum1 (let [v (dsum 1)] [v (deref bumps)]))
(reset! bumps 0)
(def d-dbl-sum3 (let [v (dsum 3)] [v (deref bumps)]))
(reset! bumps 0)
(def d-dbl-long (let [v (dlong 4)] [v (deref bumps)]))

;; ── a Long answer: tag 1, a handle read as the long
(alter-var-root (var dstep) (fn [_] (fn [x k] (swap! bumps inc) (+ x 100))))
(reset! bumps 0)
(def d-lng-sum1 (let [v (dsum 1)] [v (deref bumps)]))
(reset! bumps 0)
(def d-lng-sum3 (let [v (dsum 3)] [v (deref bumps)]))
(reset! bumps 0)
(def d-lng-long (let [v (dlong 4)] [v (deref bumps)]))

;; ── tag 1 with no redefinition (C, out/u2.md 8:07 AM ET): a long in, a Long below 5 and a Double from 5 on. The bump
;; keeps the body off the rung, so its instance answers tag 1 with the handle for every input.
(def hits (atom 0))
(defn hstep [x] (swap! hits inc) (if (< x 5) x (* 0.5 x)))
(defn hsum-l [n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (hstep i))) acc)))
(defn hsum-d [n] (loop [i 0 acc 0.0] (if (< i n) (recur (inc i) (+ acc (hstep i))) acc)))
(defn hlong [x] (+ 1 (long (hstep x))))
(reset! hits 0)
(def h-sum-l5 (let [v (hsum-l 5)] [v (deref hits)]))
(reset! hits 0)
(def h-sum-l10 (let [v (hsum-l 10)] [v (deref hits)]))
(reset! hits 0)
(def h-sum-d10 (let [v (hsum-d 10)] [v (deref hits)]))
(reset! hits 0)
(def h-long-3 (let [v (hlong 3)] [v (deref hits)]))
(reset! hits 0)
(def h-long-9 (let [v (hlong 9)] [v (deref hits)]))

(deftest before-the-redefinition
  (is (= [55 6 0] d-before)))

(deftest a-double-answer-runs-the-callee-once
  (is (= [0.5 1] d-dbl-sum1))                       ;; T1's long door: the row (+ 0 0.5), then the loop's bail
  (is (= java.lang.Double (class (first d-dbl-sum1))))
  (is (= [4.5 3] d-dbl-sum3))                       ;; one call per iteration: the bail does not call again
  (is (= [5 1] d-dbl-long)))                        ;; F3f's door: (long 4.5) by num-long over the handle

(deftest a-long-answer-runs-the-callee-once
  (is (= [100 1] d-lng-sum1))                       ;; the handle read as the long
  (is (= [303 3] d-lng-sum3))
  (is (= [105 1] d-lng-long)))

(deftest tag-1-without-a-redefinition-runs-the-callee-once
  (is (= [10 5] h-sum-l5))                          ;; T1's long door, every answer a Long: each handle read as the long
  (is (= java.lang.Long (class (first h-sum-l5))))
  (is (= [27.5 10] h-sum-l10))                      ;; a Double from i = 5: the row, then the loop's bail, no second call
  (is (= java.lang.Double (class (first h-sum-l10))))
  (is (= [27.5 10] h-sum-d10))                      ;; T1's double door
  (is (= [4 1] h-long-3))                           ;; F3f's (long x) door over a Long's handle
  (is (= [5 1] h-long-9)))                          ;; F3f's door: (long 4.5) by num-long over the handle

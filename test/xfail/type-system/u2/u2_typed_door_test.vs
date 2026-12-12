;; gaps: TS-U2.15
(ns u2-typed-door-test
  "U2 step 5b, THE TYPED CALL AT A DOOR (docs/type-system/U2-unboxing.md §2.2 (d); C, out/u2.md 7:02 AM ET): a typed
   call that is a door's operand leaves its tag to the door. Tag 0: the scalar raw. Tag 1: the handle through the
   door's own test and slow path. The callee runs once.
   Tag 1 comes back when the callee's Var no longer holds the definition: alter-var-root on a plain defn (THE LINK's
   u.t<k> member takes the Var route and answers (1, handle)). A ^:redef callee never has an instance
   (u2_redef_test.vs). The new fn bumps an atom, so each count is the number of times the callee ran:
   - dsum, (+ acc (dstep i 1)) in a loop, T1's long door: a Double answer takes the row and the loop's bail; a Long
     answer is read as the long. One call per iteration either way.
   - dlong, (+ 1 (long (dstep x 1))), F3f's long door outside a loop: the num-long row over the handle.
   Values are captured at top level, in the order the forms run, and asserted after, as u2_redef_test.vs does.
   What runs today: no call is typed until unit 1's ty-env writer lands (ty-typed-sigs answers []), so these rows run
   the generic path and pin the answers and counts the door must keep. NOT VERIFIED on today's pair: whether
   alter-var-root on a plain defn reaches an already-compiled caller (u2_redef_test.vs's alter-var-root row)."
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

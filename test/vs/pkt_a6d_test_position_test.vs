(ns pkt-a6d-test-position-test
  (:require [clojure.test :refer [deftest is]]))

;; UP1 packet A6d — a call in an `if` test is the call it is in value position. The stage-4 pre-pass gave a test's
;; call by name only the comparison-name fixes (program-runtime.wat $sv_fix_test), not the rewrites every other call
;; gets ($sv_walk): MEASURED on BASE 05abbc8c2 — a rest-param fn with no rest argument threw "Wrong number of args (1)
;; passed to a fn", a multimethod tripped `RUN-TRIP … m1` (uncatchable), a seven-argument `max` tripped `max`; each
;; answered right in value position. (A6c found the first; the Java lowering's `(if (.isEmpty x) …)` needs it.)

(defn v [o & args] true)
(defn vr [o & args] args)
(defmulti m1 identity)
(defmethod m1 1 [x] true)
(defmethod m1 :default [x] false)

(deftest a-rest-param-fn-in-a-test
  (is (= :y (if (v 1) :y :n)))
  (is (= :w (when (v 1) :w)))
  (is (= :c (cond (v 1) :c :else :d)))
  (is (= :y (if (vr 1 2) :y :n)))
  (is (= :n (if (vr 1) :y :n))))

(deftest a-multimethod-in-a-test
  (is (= :y (if (m1 1) :y :n)))
  (is (= :n (if (m1 2) :y :n)))
  (is (= :w (when (m1 1) :w))))

(deftest a-wide-associative-call-in-a-test
  (is (= :y (if (max 1 2 3 4 5 6 7) :y :n)))
  (is (= :y (if (= 7 (max 1 2 3 4 5 6 7)) :y :n))))

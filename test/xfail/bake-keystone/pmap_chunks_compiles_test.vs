;; gaps: L00-K0b · constraints: L00/C7 L00/C8
(ns pmap-chunks-compiles-test
  (:require [clojure.test :refer [deftest is testing]]))

;; L00 bake-keystone, K0b — constraints C7 and C8 of the L00 plan.
;;
;; core.vs `prog--thread-pmap-chunks--2` ran its inline-or-dispatch choice through a four-argument `if`
;; (`(if (if (< (rt-count cs) 2) true (prog-h-worker?) false) ...)`), which the analyzer rejects ("Too many arguments
;; to if"): the form could not be compiled, so no builder could be baked from the corpus. The intent (the comment above
;; the defn): fewer than two chunks run inline, and so does a call already on a worker; otherwise dispatch. This file
;; compiles (the form analyzes) and holds the inline leg: zero or one chunk is `(mapv f chunks)`.
;; The multi-chunk dispatch leg (prog-h-par-dispatch) is the auto-parallel work's (L06).

(deftest thread-pmap-chunks-serial-leg
  (testing "one chunk runs inline: f is applied to the chunk"
    (is (= [[2 3]] (thread-pmap-chunks (fn [c] (mapv inc c)) [[1 2]]))))
  (testing "no chunk, no work"
    (is (= [] (thread-pmap-chunks (fn [c] (mapv inc c)) [])))))

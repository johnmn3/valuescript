;; strict-equal? — JS `===` over the slab, the bounded body (core.vs, beside js-truthy) that replaced the
;; declaration-only name THE LINK bound to DIRECT/throw-2 (2026-11-09). Its sites: the eq short-circuit of
;; vs-equal / vs-identical?, js-falsy? / js-truthy, undefined?, the async :done tests. Contract: program-runtime's
;; $ident_raw / $eq_raw (program_runtime.vs) — both nil → true; two blocks → the same offset; numbers by value across
;; INT32 / FLOAT64, NaN never; strings by content; booleans and nil by word; a mixed pair → false. The two long-red
;; forms are pinned too: up1_value_model_test's (undefined? 1) / (undefined? nil) and async_protocol_pins_test's
;; async :done tests (WALLED(run: form N vs.core/strict-equal?) on pair 2f21adcad000bcca).
;; iter-seq over a {:next fn} (js-truthy's one caller, core.vs iter-seq) is pinned below since C1 (2026-11-09). This
;; file's first cut left it out: MEASURED then on the probe pair bfbf1d2b221250a6, `(vec (vs.core/iter-seq {:next …}))`
;; → RUN-TRIP vs.core/host-lazy-seq — iter-seq reached vs-lazy-seq → host-lazy-seq, the declared HOST stub of
;; .unresolved-callees (`# HOST`), a wall of its own that was not strict-equal?'s. C1 made vs-lazy-seq the native
;; carrier (lazy-seq*) and iter-seq's cell the native lazy-cell, so the :done read — (strict-equal? x false) through
;; js-truthy — is reached and pinned by the walk itself; js-truthy / js-falsy? stay pinned by direct calls as well
;; (their `false` / `0` literal sites are exactly the shapes the emitter's eq-arm leaves to the body).
(ns strict-equal-pins-test
  (:require [clojure.test :refer [deftest testing is]]))

(deftest strict-equal-scalars
  (testing "same type and value"
    (is (= true  (vs.core/strict-equal? 1 1)))
    (is (= true  (vs.core/strict-equal? "ab" (str "a" "b"))))   ;; content, never address
    (is (= true  (vs.core/strict-equal? true true)))
    (is (= true  (vs.core/strict-equal? false false)))
    (is (= true  (vs.core/strict-equal? nil nil))))
  (testing "numbers compare by value across reps, as JS === does"
    (is (= true  (vs.core/strict-equal? 1 1.0)))
    (is (= true  (vs.core/strict-equal? 0 -0.0)))
    (is (= true  (vs.core/strict-equal? 2.5 2.5)))
    (is (= false (vs.core/strict-equal? 1 2)))
    (is (= false (vs.core/strict-equal? ##NaN ##NaN))))
  (testing "keywords by their text ($eq_raw's keyword arm) — no core.vs site compares keywords; the bound is pinned here"
    (is (= true  (vs.core/strict-equal? :a :a)))
    (is (= false (vs.core/strict-equal? :a :b))))
  (testing "different types are never strictly equal"
    (is (= false (vs.core/strict-equal? 1 "1")))
    (is (= false (vs.core/strict-equal? 0 false)))
    (is (= false (vs.core/strict-equal? "" 0)))
    (is (= false (vs.core/strict-equal? nil false)))
    (is (= false (vs.core/strict-equal? "" nil)))
    (is (= false (vs.core/strict-equal? nil 0)))))

(deftest strict-equal-blocks
  (testing "a block is identical only to itself"
    (let [v [1 2] w (conj [1] 2) m {:a 1}]
      (is (= true  (vs.core/strict-equal? v v)))
      (is (= true  (vs.core/strict-equal? m m)))
      (is (= v w))                                   ;; equal by value …
      (is (= false (vs.core/strict-equal? v w)))     ;; … two blocks, not ===
      (is (= false (vs.core/strict-equal? v 1)))
      (is (= false (vs.core/strict-equal? 1 v)))
      (is (= false (vs.core/strict-equal? nil v)))
      (is (= false (vs.core/strict-equal? v nil))))))

(deftest strict-equal-sites
  (testing "undefined? — up1_value_model_test's long-red form: js-typeof never answers \"undefined\" on the slab"
    (is (= false (undefined? 1)))
    (is (= false (undefined? nil)))
    (is (= false (undefined? "undefined"))))
  (testing "js-falsy? / js-truthy — the complement leg and the two bodies called directly (core.vs js-falsy? / js-truthy)"
    (is (= true  ((complement even?) 3)))
    (is (= false ((complement even?) 2)))
    (is (= [true true true true true true true]
           [(vs.core/js-falsy? false) (vs.core/js-falsy? nil) (vs.core/js-falsy? 0) (vs.core/js-falsy? 0.0)
            (vs.core/js-falsy? -0.0) (vs.core/js-falsy? "") (vs.core/js-falsy? ##NaN)]))      ;; JS `!v`: the five falsy values
    (is (= [false false false false false]
           [(vs.core/js-falsy? 1) (vs.core/js-falsy? "0") (vs.core/js-falsy? []) (vs.core/js-falsy? true) (vs.core/js-falsy? :a)]))
    (is (= [false false true true true true]
           [(vs.core/js-truthy false) (vs.core/js-truthy nil) (vs.core/js-truthy 0) (vs.core/js-truthy "")
            (vs.core/js-truthy true) (vs.core/js-truthy [])])))                                  ;; Clojure truthiness
  (testing "the async :done tests — async_protocol_pins_test's long-red form (make-async-iterator, the *-async-step family)"
    (is (= [2 3 4] (async-to-array (vs.core/map-async inc [1 2 3]))))
    (is (= [1 2]   (async-to-array (vs.core/take-while-async #(< % 3) [1 2 3 4])))))
  (testing "iter-seq over a {:next fn} — js-truthy's one caller (core.vs iter-seq): each cell's :done read is (strict-equal? x false)"
    (let [n (atom 0)
          it {:next (fn [] (let [i (swap! n inc)] (if (> i 3) {:done true} {:done false :value i})))}]
      (is (= [1 2 3] (vec (vs.core/iter-seq it))))))
  (testing "vs-equal's === short-circuit — disj of a collection member (set-disj-deep-one → vs-equal)"
    (is (= #{:a} (disj #{:a [1 2]} [1 2])))))

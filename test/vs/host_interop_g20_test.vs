(ns host-interop-g20-test
  "HI-G20 — set! on foreign props (PARTIAL, follows gaps 1-3).

  VSv1: (set! (.-p obj) v), (set! js/a.b v). VSv2: set! covers locals/env slots
  (IR_OP_SET_BANG); there are no foreign props to set.

  HI-G20-01 (foreign prop refused) is in hi_repl_refusals_test.vs."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-g20-02-set!-locals-still-works
  (testing "set! on locals answers the new value"
    (is (= 2 (let [x 1] (set! x 2) x)))))

(deftest hi-g20-03-js-undefined-shim
  (testing "js/undefined resolves and is the no-value sentinel (nil)"
    (is (nil? js/undefined))))

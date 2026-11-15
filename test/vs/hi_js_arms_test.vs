;; work: L15 host-interop · constraint: C2, gap G1 (decided)
;; The roster of `js/` names a program may spell answers JS semantics on the compiled path: the program-runtime rows
;; (prog:js/Number, isNaN, parseFloat, parseInt, process.exit, kr.atom_peek), the ground rows (Math.abs, Math.trunc,
;; Number.isInteger, Array.isArray, Object.is), the leg-lowered classes (Error., Date.) and js/undefined. Every other
;; js/ name is refused at analysis (C1; the roster block `BEGIN JS-ARMS` of vs/src/vs/analyzer_scope.vs, held equal to
;; the artifact's rows by the roster gate in the work's done bar). Replaces HI-G1-02/03: a 38-name inventory of named
;; traps and a `(not (contains? ... "js/process.exit"))` tautology. js/process.exit cannot run under `vs test`; the
;; harness pins it (vs/test/host-exception/run). js/Number.isNaN, js/Number.isFinite and js/Object.is are
;; test-xfail/host-interop/hi_js_number_rows_test.vs (a raw 0/1 answer a program cannot decode); js/Array.isArray's
;; class-code answer is documented in abi.md §The js/ names, not asserted here.
(ns hi-js-arms-test
  "L15 C2: the js/ names the artifact serves answer their JS values."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-c2-js-arms-answer-js-semantics
  (testing "Math, parse and predicate rows"
    (is (= 3 (js/Math.abs -3)))
    (is (= 3 (js/Math.trunc 3.7)))
    (is (= 16 (js/parseInt "0x10" 16)))
    (is (= 3.14 (js/parseFloat "3.14")))
    (is (true? (js/isNaN "x")))
    (is (= 42 (js/Number "42")))
    (is (true? (js/Number.isInteger 3.0))))
  (testing "undefined, and the leg-lowered classes"
    (is (nil? js/undefined))
    (is (= "boom" (ex-message (js/Error. "boom"))))
    (is (= 5 (js/Date. 5)))
    (is (< 1700000000000 (js/Date.) 2000000000000)))
  (testing "the atom version row"
    (is (some? (js/kr.atom_peek (atom 1))))))

;; HI-G2-04, moved here with host_interop_g2_test.vs's retirement (L15 §3): the leg's js/Error. carries its message
(deftest hi-g2-04-js-error-ctor-in-closed-set
  (testing "(js/Error. msg) resolves and carries the message"
    (let [e (js/Error. "boom")]
      (is (= "boom" (ex-message e))))))

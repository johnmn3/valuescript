(ns host-interop-g14-test
  "HI-G14 — number coercion at the boundary (CORRECTNESS, deliberate narrowings).

  VSv1: every number an f64; JS coercion everywhere. VSv2: numeric tower;
  shims TRAP outside their domain (loud narrowings).

  HI-G14-01 (trunc traps on non-numbers) is retired with host_interop_g14_trunc_test.vs
  (L15): the trap is a wasm unreachable by design (program_runtime.vs), which walls a file
  forever; vs/docs/abi.md §The js/ names documents it. HI-G14-03/04 pinned the defects
  (nil for false, a trap for ##NaN, \"4.5\" -> 4) as the contract; L15 C19/C20 fix them —
  hi_js_number_rows_test.vs."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-g14-02-math-trunc-js-semantics-on-numbers
  (testing "Math.trunc answers JS semantics on the numeric domain (toward zero)"
    (is (= 3 (js/Math.trunc 3.7)))
    (is (= -3 (js/Math.trunc -3.7)))
    (is (= 5 (js/Math.trunc 5)))
    ;; Math.trunc(-0.5) is -0.0 (JS semantics); -0.0 is not = 0 in VS, so use 0.5
    (is (= 0 (js/Math.trunc 0.5)))))

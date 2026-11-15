(ns host-interop-g5-test
  "HI-G5 — promises / async (MISSING, inherent to the sync model).

  VSv1: (js-await expr) / @@x compiled to real await. VSv2: the linked program
  is synchronous (no event loop).

  HI-G5-03 (js/Promise.resolve ordering) is retired with host_interop_g5_promise_test.vs
  (L15): js/Promise.resolve is no arm of the artifact, refused at analysis in a user
  namespace (L15 C1, test-xfail/host-interop/hi_js_name_refused_test.vs).

  NOTE on HI-G5-02: the plan claims @@(future 42) gaps at w6-emit-typed's
  :else. Measured 2026-10-11: it compiles, links, and answers 42 (the future
  runs inline, deref never blocks). Pinned as measured."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-g5-01-js-await-is-identity
  (testing "(js-await x) = x: the operand unchanged, evaluated eagerly"
    (is (= 42 (js-await 42)))
    (is (= 3 (js-await (+ 1 2))))))

(deftest hi-g5-02-js-await-future-evaluates
  (testing "@@(future 42) answers 42 (no suspension; the future runs inline)"
    (is (= 42 @@(future 42)))))

(deftest hi-g5-04-thread-future-runs-inline
  (testing "the thunk runs at once on the single thread; deref never blocks"
    (let [a (atom 0)
          f (future (swap! a inc) 42)]
      (is (= [1 42 1] [@a (deref f) @a])))))

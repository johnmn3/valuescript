;; CC-MISC-01 — `assert*` (the fn) is callable.
;;
;; Severity: missing (gap doc §12-E).
;; Steps: (assert* true "msg") → nil; (assert* false "boom") → throws with message
;;   containing "boom"; (binding [*assert* false] (assert* false "x")) → nil (no throw).
;; Expected (VSv1): (test, message) — no-op when *assert* is false or test is truthy;
;;   else emits an `assertion-failed` signal and throws
;;   (1b37d45e:src/vs/runtime.js:3010).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `assert*`.
;;   The `assert` MACRO exists (expand-assert, vs/src/vs/macros.vs:1101) but expands
;;   inline and never calls `assert*` — and never consults `*assert*` either
;;   (CC-COR-ASSERT-ELISION, a live bug with its own failing test).
(ns cc-misc-01-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(deftest assert*-fn-contract
  (testing "truthy test → nil"
    (is (nil? (assert* true "msg"))))
  (testing "false test → throws, message preserved"
    (let [e (caught (fn [] (assert* false "boom")))]
      (is (not= :returned e) "it threw")
      (is (re-find #"boom" (str (ex-message e))))))
  (testing "*assert* false → no-op even for a false test"
    (is (nil? (binding [*assert* false] (assert* false "x"))))))

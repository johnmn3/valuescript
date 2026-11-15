(ns binding-conveyance-test
  "Tests that dynamic bindings are conveyed to futures on real workers.
   Port of bound-fn / binding conveyance tests from cljs-thread."
  (:require [clojure.test :refer [deftest testing is]]))

(def ^:dynamic *x* :unset)

;; ── Binding conveyance to futures ─────────────────────────────────

(deftest binding-conveyed-to-future
  (testing "future inherits parent's dynamic bindings"
    (binding [*x* :conveyed]
      (is (= :conveyed @@(future *x*))
          "future should see :conveyed via binding conveyance"))))

(deftest binding-overrides-root-in-future
  (testing "binding overrides root value in future"
    (binding [*x* :override]
      (let [f (future *x*)]
        (is (= :override @f)
            "future should see the overridden value")))))

(deftest nested-binding-conveyed
  (testing "innermost binding is what the future sees"
    (binding [*x* :outer]
      (binding [*x* :inner]
        (is (= :inner @@(future *x*))
            "future should see innermost binding")))))

;; ── bound-fn with binding active ──────────────────────────────────

(deftest bound-fn-captures-binding
  (testing "bound-fn captures current binding value"
    (binding [*x* :captured]
      (let [f (bound-fn [] *x*)]
        (binding [*x* :later]
          (is (= :captured (f))
              "bound-fn should return captured value, not later"))))))

(deftest bound-fn-in-future-with-binding
  (testing "bound-fn in future preserves captured binding"
    (binding [*x* :bound-val]
      (let [f (bound-fn [] *x*)]
        (is (= :bound-val @@(future (f)))
            "bound-fn called inside future preserves captured binding")))))

;; ── Nested bound-fn ───────────────────────────────────────────────

(deftest nested-bound-fn
  (testing "nested bound-fn captures correct layers"
    (binding [*x* :first]
      (let [f1 (bound-fn [] *x*)]
        (binding [*x* :second]
          (let [f2 (bound-fn [] [(f1) *x*])]
            (is (= [:first :second] (f2))
                "nested bound-fn should capture both layers")))))))

(deftest bound-fn-from-function-result
  (testing "bound-fn returned from function preserves binding"
    (let [make-bf (fn [] (binding [*x* :inside]
                           (bound-fn [] *x*)))]
      (binding [*x* :outside]
        (is (= :inside ((make-bf)))
            "bound-fn as result preserves definition-time binding")))))

;; ── Print results ─────────────────────────────────────────────────

(let [r (deref *test-results*)]
  (println (str "\nbinding-conveyance-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))

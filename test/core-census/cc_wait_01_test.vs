;; CC-WAIT-01 — `waitable-set` construction and validation.
;;
;; Severity: missing (gap doc §12-B; 0f37cf564:GAP-CORE-CENSUS.md §B).
;; Steps: (waitable-set [f1 f2]) → truthy; (waitable-set nil) → empty set;
;;   (waitable-set 42) → throws TypeError; (waitable-set? (waitable-set [])) → true;
;;   (waitable-set? {}) → false.
;; Expected (VSv1): accepts nil/array/iterable/VSv1 collections; throws
;;   `TypeError('waitable-set: expected collection of VFutures')` otherwise
;;   (1b37d45e:src/vs/runtime.js:5864, :5975).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `waitable-set` and `waitable-set?`.
;; VFuture construction is covered by the async subsystem plan; here `future` stands in.
(ns cc-wait-01-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(deftest waitable-set-construction
  (testing "a vector of futures builds a truthy set"
    (let [f1 (future 1) f2 (future 2)]
      (is (waitable-set [f1 f2]))))
  (testing "nil builds an empty set"
    (let [ws (waitable-set nil)]
      (is (waitable-set? ws))))
  (testing "a non-collection member arg throws TypeError"
    (let [e (caught (fn [] (waitable-set 42)))]
      (is (not= :returned e) "it threw")
      (is (re-find #"waitable-set" (str (ex-message e)))
          "the TypeError names waitable-set"))))

(deftest waitable-set?-predicate
  (testing "a set is a set"
    (is (waitable-set? (waitable-set []))))
  (testing "non-sets are not sets"
    (is (not (waitable-set? {})))
    (is (not (waitable-set? nil)))
    (is (not (waitable-set? [])))))

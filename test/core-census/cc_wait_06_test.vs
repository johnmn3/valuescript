;; CC-WAIT-06 — non-set / non-future members are inert, not fatal.
;;
;; Severity: missing (gap doc §12-B).
;; Steps: (poll-any 42) → throws TypeError; (waitable-set? nil) → false;
;;   a set containing a non-VFuture member: poll-any skips it.
;; Expected (VSv1): per-op TypeError guards naming the op (`poll-any: not a
;;   waitable-set`); non-VFuture members stay listed but don't feed the signal
;;   (1b37d45e:src/vs/runtime.js:5897).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `poll-any`, `waitable-set?`,
;;   `waitable-set`.
(ns cc-wait-06-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- caught [thunk] (try (thunk) :returned (catch :default e e)))

(deftest wait-ops-reject-non-sets
  (testing "(poll-any 42) throws a TypeError naming the op"
    (let [e (caught (fn [] (poll-any 42)))]
      (is (not= :returned e) "it threw")
      (is (re-find #"poll-any" (str (ex-message e)))
          "the error names the offending op")))
  (testing "(wait-any 42) and (wait-all 42) throw the same way"
    (doseq [op [wait-any wait-all]]
      (let [e (caught (fn [] (op 42)))]
        (is (not= :returned e) "it threw")))))

(deftest non-future-members-are-inert
  (testing "(waitable-set? nil) is false"
    (is (not (waitable-set? nil))))
  (testing "a non-VFuture member is skipped, not fatal"
    (let [s (future 1)
          ws (waitable-set [s :not-a-future])
          v (poll-any ws)]
      (is (= 1 (second v)) "the real member still resolves through poll-any"))))

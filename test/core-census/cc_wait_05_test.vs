;; CC-WAIT-05 — cross-thread wakeup (resolver on worker A, waiter on worker B).
;;
;; Severity: missing (gap doc §12-B).
;; Steps: waitable-set shared across workers; waiter parks in wait-any on worker B.
;;   Worker A resolves a member; assert worker B wakes with the [vf value] pair.
;;   30s watchdog — a missed wakeup is a hang, i.e. failure.
;;   Repeat the wakeup 200 times; assert no lost notifications.
;; Expected (VSv1): member resolvers bump the set's signal slot via the subscriber walk;
;;   waiters wake in one hop (1b37d45e:src/vs/runtime.js B.4 header comment).
;; Actual (VSv2, verified 2026-10-11): SIG-UNRESOLVED for `waitable-set`, `wait-any`.
;; NOTE: as in CC-WAIT-03/04, sleep-then-yield futures stand in for externally-resolved
;;   VFutures; the waiter itself still parks on worker B via `future`.
(ns cc-wait-05-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- watch
  "Run (thunk) in a future; return its value, or ::tripped if ms elapse first."
  [ms thunk]
  (let [done (atom false)
        f (future (let [v (thunk)] (reset! done true) v))
        deadline (+ (System/currentTimeMillis) ms)]
    (loop []
      (cond @done @f
            (> (System/currentTimeMillis) deadline) ::tripped
            :else (do (Thread/sleep 5) (recur))))))

(deftest cross-thread-wakeup
  (testing "waiter on worker B wakes when worker A's member settles"
    (let [member (future (Thread/sleep 300) :resolved)
          ws (waitable-set [member])
          waiter (future (wait-any ws))
          v (watch 30000 (fn [] @waiter))]
      (is (not= ::tripped v) "the waiter woke up")
      (when (not= ::tripped v)
        (is (= 2 (count v)) "a [vf value] pair")
        (is (= :resolved (second v))))))
  (testing "no lost notifications over 200 iterations"
    (is (every? true?
                (for [i (range 200)]
                  (let [member (future (Thread/sleep 5) i)
                        ws (waitable-set [member])
                        v (watch 10000 (fn [] @(future (wait-any ws))))]
                    (and (not= ::tripped v) (= i (second v)))))))))

;; gaps: T12 · constraints: C11
;;
;; `thread-shutdown` answers nil (VSv1 1b37d45e:src/vs/runtime.js:6186-6189) and closes the pool: a later spawn throws
;; java.util.concurrent.RejectedExecutionException (java.util.concurrent.ExecutorService's contract after shutdown,
;; which VSv1's pool shutdown stood for). A future made before the shutdown keeps its value. Its own file: the pool
;; stays closed for the rest of the program.
(ns pool-shutdown-test
  "L05 C11: thread-shutdown."
  (:require [clojure.test :refer [deftest testing is]]
            [vs.thread :as th]))

(deftest shutdown-rejects-later-spawns
  (let [before (th/thread-future (fn [] 1))]
    (testing "thread-shutdown answers nil"
      (is (nil? (th/thread-shutdown))))
    (testing "a future made before the shutdown keeps its value"
      (is (= 1 (th/thread-join before))))
    (testing "a spawn after it throws RejectedExecutionException"
      (is (= :rejected (try (th/thread-future (fn [] 2))
                            (catch java.util.concurrent.RejectedExecutionException _ :rejected)))))))

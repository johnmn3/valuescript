;; gaps: ASYNC-06 · constraints: C14
;;
;; VSv1: 1b37d45e:src/vs/macros.js :1082-1111: `(spawn & body)` => `(thread-spawn (fn [] body...))`; a leading
;; conveyance vector is skipped (accepted, ignored) => `(thread-spawn (fn [] body...))`; `(spawn {:id :name})` =>
;; `(thread-spawn {:id :name})`, a named worker handle (runtime.js :5804-5813), and on a backend with no workers a
;; clear error, never a mis-execution. Serial leg: no persistent worker exists, so the named spawn refuses
;; loudly naming the missing capability. Mesh leg: vs/wasm-threads/tests/progs/named_worker.vs.
(ns named-spawn-test
  "L13 C14: spawn."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest named-spawn-refuses
  (testing "(spawn {:id :w1}) on a leg with no mesh throws UnsupportedOperationException naming the capability"
    (is (thrown-with-msg? UnsupportedOperationException #"named persistent workers need the mesh host"
                          (spawn {:id :w1})))))

(deftest spawn-conveyance-vector-is-not-opts-map
  (testing "(spawn [x] body) skips the vector; the body runs and its future answers the value"
    (let [x 1]
      (is (= 2 @(spawn [x] (+ x 1)))))))

(deftest spawn-body
  (testing "(spawn body) is a future"
    (is (future? (spawn (+ 1 2))))
    (is (= 3 @(spawn (+ 1 2))))))

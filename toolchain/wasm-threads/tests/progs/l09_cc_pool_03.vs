(ns l09-cc-pool-03
  "L09 CC-POOL-03 (mesh leg of test/core-census/cc_pool_03_test.vs): `thread-shutdown` terminates the pool and answers nil,
   and the process exits (the row's own rc 0 inside its bound: no lingering worker handle holds it open). It runs in its
   own mesh process (the test file's HARNESS CONSTRAINT: shutdown kills workers). Prints `cc-pool-03: PASS` or
   `cc-pool-03: FAIL <labels>`. Run with --workers 2."
  (:require [vs.thread :as th]))
(when (zero? (th/worker-id))
  (let [bad (atom [])
        chk (fn [label ok] (when-not ok (reset! bad (conj @bad label))))]
    (thread-configure-pool {:threads ["w1" "w2"]})
    (chk "pcalls-before" (= [1] (thread-pcalls (fn [] 1))))
    (chk "shutdown-nil" (nil? (thread-shutdown)))
    (println "cc-pool-03:" (if (empty? @bad) "PASS" (str "FAIL " (pr-str @bad))))))

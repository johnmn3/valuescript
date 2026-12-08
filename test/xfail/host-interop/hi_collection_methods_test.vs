;; gaps: L15-C7 · constraints: L15/C7
;; work: L15 host-interop · constraint: C7, compiled path
;; Clojure citation: (.count c) is IPersistentCollection.count(), (.nth v i) Indexed.nth(), (.get m k) ILookup.valAt() -
;; they answer count/nth/get. RED today: `RUN-TRIP form 0 count` (an uncatchable trip) -- the file is WALLED.
(ns hi-collection-methods-test
  "L15 C7: (.count c), (.nth v i), (.get m k) on a VS collection."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest hi-c7-collection-methods-answer-clojure
  (testing "count, nth, get as methods"
    (is (= 3 (.count [1 2 3])))
    (is (= 2 (.nth [1 2 3] 1)))
    (is (= 1 (.get {:a 1} :a)))
    (is (= 2 (.count #{1 2})))))

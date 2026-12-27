#vs/dialect "clj"
(ns library-rest-fn-value-test
  "A library function with a rest parameter, read as a value and called with more arguments than its fixed ones.
   MEASURED before (2026-12-27, a program run from its records): past three arguments each threw \"Wrong number of args (n)
   passed to a fn\"; usermanager stopped at instaparse.core's (alter-meta! (var transform) assoc :doc … :column …)."
  (:require [clojure.test :refer [deftest is]]))

(def x 1)

(deftest a-rest-fn-as-a-value
  (is (= 1 (:a (alter-meta! #'x assoc :a 1))))
  (is (= 2 (:b (alter-meta! #'x assoc :a 1 :b 2))))
  (is (= 3 (:c (alter-meta! #'x assoc :a 1 :b 2 :c 3))))
  (is (= 5 (:e (alter-meta! #'x assoc :a 1 :b 2 :c 3 :d 4 :e 5))))
  (is (= {:a 1 :b 2 :c 3 :d 4 :e 5} (apply assoc {} :a 1 :b 2 [:c 3 :d 4 :e 5])))
  (is (= {:a 1 :b 2 :c 3} (swap! (atom {}) assoc :a 1 :b 2 :c 3)))
  (is (= [1 2 3 4 5 6] ((fn [f] (f [1] 2 3 4 5 6)) conj)))
  (is (thrown? clojure.lang.ArityException ((fn [f] (f 1 2 3 4 5)) constantly))))

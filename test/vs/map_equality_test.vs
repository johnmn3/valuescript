(ns map-equality-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Pins the 2026-09-11 fix in runtime_host.vs -equals-knc-arm: two maps with
;; the same entries are `=` whatever their origin (literal, assoc, zipmap,
;; into) and whatever their key type; before the fix every non-empty map
;; compared false because the knc arm converted both sides through a stale
;; knc-to-eve and compared the conversions as plain objects.

(deftest map-value-equality
  (testing "literal maps with the same entries are equal"
    (is (= {:a 1} {:a 1}))
    (is (= {:a 1 :b 2} {:a 1 :b 2}))
    (is (= {:a 1 :b 2} {:b 2 :a 1}))
    (is (= {"a" 1} {"a" 1}))
    (is (= {1 2} {1 2}))
    (is (= {:a nil} {:a nil})))
  (testing "maps built by different constructors are equal by value"
    (is (= {:a 1} (assoc {} :a 1)))
    (is (= (assoc {} :a 1) (assoc {} :a 1)))
    (is (= (zipmap [:a :b] [1 2]) {:a 1 :b 2}))
    (is (= (into {} [[:a 1] [:b 2]]) {:a 1 :b 2}))
    (is (= (hash-map :a 1) (array-map :a 1))))
  (testing "nested values compare by value"
    (is (= {:a [1 2]} {:a [1 2]}))
    (is (= {:a {}} {:a {}}))
    (is (= {:a {:b {:c 1}}} {:a {:b {:c 1}}}))
    (is (= [{:a 1} {:b 2}] [{:a 1} {:b 2}])))
  (testing "different maps are not equal"
    (is (not= {:a 1} {:a 2}))
    (is (not= {:a 1} {:b 1}))
    (is (not= {:a 1} {:a 1 :b 2}))
    (is (not= {:a 1} {}))
    (is (not= {:a {:b 1}} {:a {:b 2}})))
  (testing "the empty map and the other collections are unchanged"
    (is (= {} {}))
    (is (= #{1 2} #{2 1}))
    (is (= [1 2] [1 2]))
    (is (= (list 1 2) [1 2]))
    (is (= (first {:a 1}) [:a 1]))))

(deftest map-equality-in-atoms-and-derefs
  (testing "a map read back from an atom equals its source"
    (let [a (atom {:name "eve"})]
      (is (= {:name "eve"} @a))
      (swap! a assoc :version 1)
      (is (= {:name "eve" :version 1} @a)))))

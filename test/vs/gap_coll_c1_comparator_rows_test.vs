;; gap_coll_c1_comparator_rows_test.vs — L08 C1 (GAP-COLL-1).
;;
;; A sorted collection's comparator IS its equality: every lookup and update row answers by the comparator —
;; get, contains?, assoc, dissoc, set conj, set invoke, disj. Comparator-equal keys are ONE entry, and the entry
;; keeps the key it was stored under.
;;
;; Mirrors: VSv1 1b37d45e:src/vs/eve/rbtree.js:355-365 (lookupNode: cmp(key, nodeK) < 0 / > 0 / else the node),
;; :233-247 (insertNode), :300-343 (deleteNode); core.js:2266-2282 (sortedMap / sortedSet binary search: found =>
;; the value is replaced, the stored key stays). Clojure: PersistentTreeMap.assoc (replace keeps t.key),
;; .without, .containsKey / .entryAt; PersistentTreeSet.cons / .disjoin / .get (the stored member).
;; The fixture is the first-round plan's: "a" and "b" compare 0 under len-cmp.
;;
;; The first six deftest names are the first-round file's (vs/test/vs/gap_coll_sorted_comparator_test.vs, whose
;; assertions the audit found honest); the assoc test gains the stored-key assertion and `disj` is new. The
;; reduce-over-a-comparator-accumulator defect has its own file (gap_coll_c1b_reduce_comparator_test.vs): a throw
;; there walls a whole file.
;;
;; Run: vs test gap_coll_c1_comparator
(ns gap-coll-c1-comparator-rows-test
  (:require [clojure.test :refer [deftest is testing]]))

(def len-cmp (fn [a b] (compare (count a) (count b))))
(def m1 (sorted-map-by len-cmp "a" 1))
(def s1 (sorted-set-by len-cmp "a"))

(deftest sorted-map-by-comparator-get-lookup
  (testing "get by a comparator-equal key finds the entry"
    (is (= 1 (get m1 "b")))))

(deftest sorted-map-by-comparator-contains
  (testing "contains? by a comparator-equal key"
    (is (= true (contains? m1 "b")))))

(deftest sorted-map-by-comparator-assoc-duplicate-entries
  (testing "assoc of a comparator-equal key replaces the entry instead of duplicating it, keeping the stored key"
    (let [m2 (assoc m1 "b" 2)]
      (is (= 1 (count m2)) "comparator-equal keys are one entry")
      (is (= 2 (get m2 "a")))
      (is (= 2 (get m2 "b")))
      (is (= ["a" 2] (first (seq m2))) "PersistentTreeMap.replace keeps the stored key"))))

(deftest sorted-map-by-comparator-dissoc
  (testing "dissoc by a comparator-equal key removes the entry"
    (is (= 0 (count (dissoc m1 "b"))))))

(deftest sorted-set-by-comparator-conj-duplicate
  (testing "conj of a comparator-equal member keeps one member, the stored one"
    (let [s2 (conj s1 "b")]
      (is (= 1 (count s2)))
      (is (= ["a"] (vec s2))))))

(deftest sorted-set-by-comparator-get-member
  (testing "set-as-function lookup by a comparator-equal member returns the stored member"
    (is (= "a" (s1 "b")))))

(deftest sorted-set-by-comparator-disj
  (testing "disj by a comparator-equal member removes the stored member (PersistentTreeSet.disjoin)"
    (is (= 0 (count (disj s1 "b"))))))

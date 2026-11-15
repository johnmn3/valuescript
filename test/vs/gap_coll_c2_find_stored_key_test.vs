;; gap_coll_c2_find_stored_key_test.vs — L08 C2 (GAP-COLL-1 residual: `find`).
;;
;; `find` on a sorted collection answers the entry whose key is the STORED key — the one that compares 0 to the
;; probe — not the probe key. Clojure: PersistentTreeMap.entryAt(key) walks by the comparator and returns the tree
;; Node (an IMapEntry whose key() is the stored key); RT.find -> entryAt. So (find (sorted-map-by len-cmp "a" 1) "b")
;; is ["a" 1] and (find (sorted-map 1 :a) 1.0) is [1 :a] ((compare 1 1.0) is 0). VSv1 rbtree.js:355-365 lookupNode
;; returns the node h, whose key is the stored one. The residual is the re-check's missed[0]
;;: core.vs prog--find--2 built the entry from the
;; PROBE (rt-stored-key canonicalises the probe, it never consults the collection).
;;
;; Run: VS_TEST_DIR=test-xfail/collections vs test gap_coll_c2
(ns gap-coll-c2-find-stored-key-test
  (:require [clojure.test :refer [deftest is testing]]))

(def len-cmp (fn [a b] (compare (count a) (count b))))
(def m1 (sorted-map-by len-cmp "a" 1))

(deftest find-answers-the-stored-key-under-a-custom-comparator
  (testing "the entry's key is the stored one"
    (is (= ["a" 1] (find m1 "b")))
    (is (= ["a" 2] (find (assoc m1 "b" 2) "b")))))

(deftest find-answers-the-stored-key-under-compare
  (testing "a Double probe finds the stored Long key by compare, and the entry carries the Long"
    (is (= [1 :a] (find (sorted-map 1 :a) 1.0)))
    (is (= [1 :a] (find (sorted-map 1 :a 2 :b) 1.0)) "a map past one entry")))

(deftest find-misses-stay-nil
  (testing "a probe no stored key compares 0 to answers nil"
    (is (nil? (find m1 "bb")))
    (is (nil? (find (sorted-map 1 :a 2 :b) 3)))))

;; gap_coll_c1c_empty_keeps_comparator_test.vs — L08 C1 (GAP-COLL-1: the comparator rides the collection).
;;
;; (empty m) of a sorted-map-by / sorted-set-by that carries METADATA keeps the comparator: Clojure's
;; PersistentTreeMap.empty() is `new PersistentTreeMap(meta(), comp)`, and PersistentTreeSet.empty() likewise.
;; Measured 2026-10-13 on the integrated builder: (keys (assoc (empty (with-meta (sorted-map-by > 1 :a) {:t 1})) 7 :x 9 :y))
;; answers [7 9] — core.vs `empty` carries the metadata through program-runtime `rt-meta-carry`, whose last line is
;; root_with_meta: it writes the metadata over the root's slot, and the slot IS the comparator box.
;;
;; Run: VS_TEST_DIR=test-xfail/collections vs test gap_coll_c1c
(ns gap-coll-c1c-empty-keeps-comparator-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest empty-of-a-sorted-map-by-with-metadata-keeps-its-comparator
  (let [m (with-meta (sorted-map-by > 1 :a 3 :c 2 :b) {:tag :m})
        e (empty m)]
    (is (= {:tag :m} (meta e)) "the metadata is carried")
    (is (= [9 7] (keys (assoc e 7 :x 9 :y))) "and so is the comparator")))

(deftest empty-of-a-sorted-set-by-with-metadata-keeps-its-comparator
  (let [s (with-meta (sorted-set-by > 1 3 2) {:tag :s})
        e (empty s)]
    (is (= {:tag :s} (meta e)))
    (is (= [9 7] (vec (conj (conj e 7) 9))))))

;; gap_coll_c6_sorted_transients_test.vs — L08 C6 (GAP-COLL-1's transient half).
;;
;; A sorted collection's transient round-trips its comparator, its order and its key class: persistent! of a
;; transient build equals and orders like the persistent build, a comparator-equal lookup on the result finds the
;; entry, and a key of another class is refused on the transient path exactly as on the persistent one ("Cannot
;; compare").
;;
;; Mirrors: Clojure's PersistentTreeMap is not IEditableCollection — (transient (sorted-map)) throws — and its
;; persistent assoc throws ClassCastException on incomparable keys; VSv1 core.js:1251-1288 (transientMap of a
;; sorted-map array falls to hmCreate, an empty hash transient — VSv1's own defect, not a contract). VS's own
;; contract was vs/docs/semantics.md:37 (the collection itself) until 326c77387 gave sorted collections real
;; in-place transients (core.vs prog--transient--1). NO ruling exists on which of the two VS semantics
;; stands, so this file asserts only what Clojure fixes — the persisted value, its order, its comparator, the
;; refusal of incomparable keys — and does NOT assert whether (transient sm) is sm (master plan §2 rule 5).
;;
;; Run: VS_TEST_DIR=test-xfail/collections vs test gap_coll_c6
(ns gap-coll-c6-sorted-transients-test
  (:require [clojure.test :refer [deftest is testing]]))

(def len-cmp (fn [a b] (compare (count a) (count b))))

(defn caught [f]
  (try (f) nil (catch Exception e (ex-message e))))

(deftest a-sorted-transient-refuses-a-key-of-another-class
  (is (= "Cannot compare" (caught #(assoc! (assoc! (transient (sorted-map)) 1 :a) "x" :b))))
  (is (= "Cannot compare" (caught #(conj! (conj! (transient (sorted-set)) 1) "x"))))
  (testing "the class recorded through the transient path survives persistent!"
    (is (= "Cannot compare"
           (caught #(assoc (persistent! (assoc! (transient (sorted-map)) 1 :a)) "x" :b))))))

(deftest a-sorted-transient-round-trips-comparator-and-order
  (let [src (sorted-map-by len-cmp "a" 1)
        p (persistent! (assoc! (transient src) "ccc" 3))]
    (is (= ["a" "ccc"] (keys p)))
    (is (= 1 (get p "q")) "comparator-equal lookup on the persisted result")
    (is (= 3 (get p "xyz")))
    (is (= p (assoc src "ccc" 3)))
    (is (= 1 (count src)) "the source is untouched"))
  (is (= [3 2 1] (keys (persistent! (assoc! (transient (sorted-map-by > 1 :a 3 :c)) 2 :b)))))
  (is (= [3 2 1] (vec (persistent! (conj! (transient (sorted-set-by > 1 3)) 2)))))
  (is (= [1 2 3] (keys (persistent! (dissoc! (assoc! (transient (sorted-map 3 :c 1 :a)) 2 :b) 4))))))

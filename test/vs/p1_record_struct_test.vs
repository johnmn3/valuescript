;; p1_record_struct_test.vs — P1 record-struct (2026-12-03, GEOMEAN-LEVERS §4.2 P1; PLAN M5b): a defrecord's constructor
;; builds one struct block (program_runtime.vs $recp), a field read the slot read; the rest of the record contract answers
;; as the record map it stands for. A record struct and a record map of the same entries are one value, hash and key.
(ns p1-record-struct-test
  (:require [clojure.test :refer [deftest is]]))

(defprotocol Area (area [s]))
(defrecord Pt [x y] Area (area [_] (* x y)))
(defrecord Big [a b c d e f g h i j])

(deftest a-field-reads-its-slot
  (let [p (->Pt 3 4)]
    (is (= 3 (:x p)))
    (is (= 4 (get p :y)))
    (is (= :nf (get p :z :nf)))
    (is (nil? (:z p)))
    (is (= 12 (area p)))
    (is (= 12 (area (assoc p :w 1))))))

(deftest the-record-contract
  (let [p (->Pt 1 2)]
    (is (record? p))
    (is (map? p))
    (is (coll? p))
    (is (instance? Pt p))
    (is (= 2 (count p)))
    (is (= [[:x 1] [:y 2]] (vec (seq p))))
    (is (= [:x :y] (keys p)))
    (is (= [1 2] (vals p)))
    (is (contains? p :x))
    (is (not (contains? p :z)))
    (is (= [:y 2] (find p :y)))
    (is (= (->Pt 9 2) (assoc p :x 9)))
    (is (instance? Pt (assoc p :x 9)))
    (is (= 3 (:w (assoc p :w 3))))
    (is (instance? Pt (assoc p :w 3)))
    (is (= {:y 2} (dissoc p :x)))
    (is (not (record? (dissoc p :x))))
    (is (= {:x 1 :y 2 :z 3} (merge {:z 3} p)))
    (is (= 3 (reduce-kv (fn [a _ v] (+ a v)) 0 p)))
    (is (= {:x 1 :y 2} (into {} p)))
    (is (= {:x 1} (select-keys p [:x])))
    (is (= {:a 1} (meta (with-meta p {:a 1}))))
    (is (nil? (meta p)))
    (is (= "#p1_record_struct_test.Pt{:x 1, :y 2}" (pr-str p)))))

(deftest one-value-one-hash-one-key
  (let [p (->Pt 1 2)
        q (map->Pt {:x 1 :y 2})
        r (with-meta (->Pt 1 2) {:m 1})]
    (is (= p q))
    (is (= p r))
    (is (= (hash p) (hash q) (hash r)))
    (is (not= p {:x 1 :y 2}))
    (is (not= p (->Pt 1 3)))
    (is (= :hit (get {q :hit} p)))
    (is (= 1 (count (set [p q r]))))
    (is (= (dissoc (assoc p :w 1) :w) p))))

(deftest ten-fields
  (let [b (->Big 1 2 3 4 5 6 7 8 9 10)]
    (is (= 10 (count b)))
    (is (= 55 (reduce + (vals b))))
    (is (= b (map->Big (into {} b))))
    (is (= 10 (:j b)))))

(deftest only-its-keywords-name-its-fields
  (let [p (->Pt 1 2)]
    (is (nil? (get p "x")))
    (is (nil? (get p :other/x)))
    (is (= 1 (get (assoc p :other/x 5) :x)))
    (is (= 5 (get (assoc p :other/x 5) :other/x)))
    (is (= 3 (count (assoc p "x" 9))))))

(defrecord Dbl [^double d ^long n])
(deftest a-hinted-field-reads-back-as-written
  (let [r (->Dbl 2 3)]
    (is (= 2.0 (:d r)))
    (is (double? (:d r)))
    (is (= 3 (:n r)))
    (is (= r (map->Dbl {:d 2.0 :n 3})))))

;; the record-struct door (core.vs prog--get--2/3, landing C 2026-12-03): get's answers through the door equal the path's
(deftest the-get-door-answers-as-the-path
  (let [p (->Pt nil 2)]
    (is (nil? (:x p)))
    (is (nil? (get p :x :nf)))
    (is (= 2 (get p :y :nf)))
    (is (= :nf (get p :p1-record-struct-test/y :nf)))
    (is (= :nf (get p "y" :nf)))
    (is (= 2 (get (->Pt 1 2) :y)))))

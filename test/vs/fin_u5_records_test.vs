(ns fin-u5-records-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 5 — records, deftypes and protocols as Clojure's (program-runtime $typed_kind, the type mark a
;; deftype's constructor sets; core.vs "UP1 FINISH, unit 5"; macros.vs expand-deftype-leg-k*, -leg-kind-form,
;; expand-extend-type-leg*; analyzer.vs js-type-key, dotted-type-key). Every expectation is JVM Clojure 1.12.0's, read on
;; the work's box. Before (MEASURED on the UP1 final collation's builder, 570ba338): a record counted, seq'd and keyed
;; its :vs-type entry, (into {} r) stayed a record, a deftype instance was a map? with value equality, record? / extend
;; / extends? / extenders unresolved, (extend-protocol P Long …) missed every long.

(defrecord Fu5R [a b])
(deftype Fu5T [x])
(defprotocol Fu5P (fu5-m [this]))
(defprotocol Fu5Mark)
(deftype Fu5M [] Fu5Mark)
(defrecord Fu5Inline [] Fu5P (fu5-m [_] :inline))

(deftest fu5-record-is-a-map-of-its-fields
  (let [r (->Fu5R 1 2)]
    (is (record? r))
    (is (map? r))
    (is (= 2 (count r)))
    (is (= [:a :b] (vec (keys r))))
    (is (= [1 2] (vec (vals r))))
    (is (= [[:a 1] [:b 2]] (vec (seq r))))
    (is (= [:a :b] (reduce-kv (fn [acc k _] (conj acc k)) [] r)))
    (is (= {:a 1 :b 2} (into {} r)))
    (is (not (record? (into {} r))))
    (is (not (record? (merge {:z 1} r))))
    (is (= {:z 1 :a 1 :b 2} (merge {:z 1} r)))
    (is (record? (assoc r :a 10)))
    (is (record? (assoc r :c 3)))
    (is (= 3 (count (assoc r :c 3))))
    (is (record? (conj r {:c 3})))
    (is (record? (dissoc (assoc r :c 3) :c)))
    (is (not (record? (dissoc r :a))))
    (is (= {:b 2} (dissoc r :a)))
    (is (= {:m 1} (meta (with-meta r {:m 1}))))
    (is (record? (with-meta r {:m 1})))
    (is (not= r {:a 1 :b 2}))
    (is (= r (->Fu5R 1 2)))
    (is (= r (map->Fu5R {:a 1 :b 2})))
    (is (thrown? UnsupportedOperationException (empty r)))))

(deftest fu5-record-class-constructor
  (is (= {:a 1 :b 2 :c 3} (into {} (Fu5R. 1 2 nil {:c 3}))))
  (is (= {:m 1} (meta (Fu5R. 1 2 {:m 1} nil))))
  (is (= (Fu5R. 1 2) (Fu5R. 1 2 nil nil)))
  (is (= {:c 3} (.-__extmap (assoc (->Fu5R 1 2) :c 3))))
  (is (nil? (.-__extmap (->Fu5R 1 2)))))

(deftest fu5-deftype-is-no-map
  (let [t (->Fu5T 1)]
    (is (not (map? t)))
    (is (not (record? t)))
    (is (not (coll? t)))
    (is (= 1 (.-x t)))
    (is (= t t))
    ;; a deftype instance is a value (lane M struct-defect, 2026-11-16; the operator's ruling of 2026-11-15: "We have
    ;; strong equality in VS, with merkle hashing everywhere"): equal fields are `=`. This row was
    ;; (is (not= t (->Fu5T 1))), Clojure's Object.equals.
    (is (= t (->Fu5T 1)))
    (is (not= t (->Fu5T 2)))))

(deftest fu5-protocols
  (extend String Fu5P {:fu5-m (fn [s] (str "s:" s))})
  (is (= "s:x" (fu5-m "x")))
  (is (extends? Fu5P String))
  (is (not (extends? Fu5P Long)))
  (extend-protocol Fu5P Long (fu5-m [n] (+ n 2)))
  (is (= 3 (fu5-m 1)))
  (extend nil Fu5P {:fu5-m (fn [_] :nil)})
  (is (= :nil (fu5-m nil)))
  (is (extends? Fu5P nil))
  (is (satisfies? Fu5Mark (->Fu5M)))
  (is (= :inline (fu5-m (->Fu5Inline))))
  (is (extends? Fu5P Fu5Inline))
  (is (= 3 (count (extenders Fu5P)))))

(defprotocol Fu5Eq (fu5-eq [a b]))
(extend-protocol Fu5Eq Object (fu5-eq [a b] :obj))

(deftest fu5-nil-takes-no-object-impl
  (is (= :obj (fu5-eq 1 2)))
  (is (thrown-with-msg? IllegalArgumentException #"No implementation of method: :fu5-eq" (fu5-eq nil 1))))

(deftest fu5-merge-of-a-record-is-its-entries
  (let [r (->Fu5R 1 2)]
    (is (not (record? (merge nil r))))
    (is (= {:a 1 :b 2} (merge nil r)))
    (is (record? (merge r nil)))
    (is (= {:z 1 :a 1 :b 2} (merge {:z 1} r)))
    (is (record? (dissoc r :c)))))

;; map->Name keeps the keys past the fields (macros.vs defrecord-core). Before (MEASURED on the b9 builder): (:c m) nil.
(defrecord Fu5Ext [a b])
(deftest fu5-map-ctor-keeps-extension-keys
  (let [m (map->Fu5Ext {:a 1 :b 2 :c 3})]
    (is (record? m))
    (is (= 3 (:c m)))
    (is (= [:a :b :c] (vec (keys m))))
    (is (= (->Fu5Ext 1 2) (map->Fu5Ext {:a 1 :b 2})))))

;; protocol dispatch through a class's supertypes (core.vs prog-h-proto-find). Before (MEASURED on the b9 builder): the
;; ex-info and the atom took the Object impl; the reify, the deftype, the record and the fn found no impl.
(defprotocol Fu5Pd (fu5-fd [x]))
(extend-protocol Fu5Pd Object (fu5-fd [_] :object))
(extend-protocol Fu5Pd Throwable (fu5-fd [_] :throwable))
(extend-protocol Fu5Pd clojure.lang.IRef (fu5-fd [_] :iref))
(defprotocol Fu5Pi (fu5-fi [x]))
(extend-protocol Fu5Pi clojure.lang.IReduceInit (fu5-fi [_] :ireduce))
(deftype Fu5RT [] clojure.lang.IReduceInit (reduce [_ f init] init))
(defrecord Fu5RR [] clojure.lang.IReduceInit (reduce [_ f init] init))
(defprotocol Fu5Pr (fu5-fr [x]))
(extend-protocol Fu5Pr clojure.lang.IRecord (fu5-fr [_] :irec))
(defrecord Fu5R2 [a])
(defprotocol Fu5Pm (fu5-fm [x]))
(extend-protocol Fu5Pm clojure.lang.IMeta (fu5-fm [_] :meta))

(deftest fu5-protocol-supertypes
  (is (= :throwable (fu5-fd (ex-info "x" {}))))
  (is (= :throwable (fu5-fd (IllegalArgumentException. "x"))))
  (is (= :iref (fu5-fd (atom 1))))
  (is (= :object (fu5-fd "s")))
  (is (= :ireduce (fu5-fi (reify clojure.lang.IReduceInit (reduce [_ f init] init)))))
  (is (= :ireduce (fu5-fi (->Fu5RT))))
  (is (= :ireduce (fu5-fi (->Fu5RR))))
  (is (= [true true false] [(satisfies? Fu5Pi (->Fu5RT)) (satisfies? Fu5Pi (->Fu5RR)) (satisfies? Fu5Pi 42)]))
  (is (= [:irec true] [(fu5-fr (->Fu5R2 1)) (satisfies? Fu5Pr (->Fu5R2 1))]))
  (is (= [:meta :meta] [(fu5-fm inc) (fu5-fm (fn [] 1))])))

;; a defrecord inside a fn (its constructor of the fields' arity: analyzer.vs deftype-kind 3), and a record's __extmap /
;; __meta through the dot special form, a field when no method has the name (Clojure's Reflector), c6303
(defn- fu5-in-defn [] (defrecord Fu5Lr [x]) (:x (->Fu5Lr 7)))
(deftest fu5-record-fields-by-the-dot-form
  (is (= 7 (fu5-in-defn)))
  (is (= [{:b 2} nil {:m 1} nil]
         [(. (assoc (->Fu5R2 1) :b 2) __extmap) (. (->Fu5R2 1) __extmap)
          (. (with-meta (->Fu5R2 1) {:m 1}) __meta) (. (->Fu5R2 1) __meta)])))

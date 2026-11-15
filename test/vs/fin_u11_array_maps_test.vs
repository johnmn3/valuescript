(ns fin-u11-array-maps-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 11 — a small map iterates in insertion order, as Clojure's PersistentArrayMap does (program-runtime
;; $aord_w, $aord_enum, $zipmap_o; core.vs prog-h-kv-zip). Every expectation is JVM Clojure 1.12.0's, read on the
;; work's box. Before (MEASURED on the UP1 final collation's builder, 570ba338): (keys {:c 3 :a 1 :b 2}) (:a :b :c) —
;; the kernel's order; the class of a map named by its count.

(deftest fu11-literals-and-constructors
  (is (= [:c :a :b] (vec (keys {:c 3 :a 1 :b 2}))))
  (is (= [3 1 2] (vec (vals {:c 3 :a 1 :b 2}))))
  (is (= [:c :a :b] (mapv key (seq {:c 3 :a 1 :b 2}))))
  (is (= [:z :y :x :w :v :u :t :s :r :q] (vec (keys (array-map :z 1 :y 2 :x 3 :w 4 :v 5 :u 6 :t 7 :s 8 :r 9 :q 10)))))
  (is (= [:k0 :k1 :k2 :k3 :k4 :k5 :k6 :k7 :k8 :k9 :k10 :k11]
         (vec (keys (apply array-map (mapcat (fn [i] [(keyword (str "k" i)) i]) (range 12)))))))
  (is (= ["b" "a" 3] (vec (keys {"b" 1 "a" 2 3 4}))))
  (is (= "{:c 3, :a 1, :b 2}" (pr-str {:c 3 :a 1 :b 2}))))

(deftest fu11-writes
  (is (= [:c :a :z] (vec (keys (assoc {:c 3 :a 1} :z 9)))))
  (is (= [:c :a] (vec (keys (assoc {:c 3 :a 1} :c 9)))))
  (is (= [:c :b] (vec (keys (dissoc {:c 3 :a 1 :b 2} :a)))))
  (is (= [:c :a :b] (vec (keys (into {} [[:c 3] [:a 1] [:b 2]])))))
  (is (= [:e :d :c :b :a] (vec (keys (reduce (fn [m k] (assoc m k k)) {} [:e :d :c :b :a])))))
  (is (= [:a :c :b] (vec (keys (merge {:a 1} {:c 3 :b 2})))))
  (is (= (mapv (fn [i] (keyword (str "k" i))) (range 8))
         (vec (keys (reduce (fn [m i] (assoc m (keyword (str "k" i)) i)) {} (range 8))))))
  (is (= [:a :b :c] (vec (keys (update-vals (array-map :a 1 :b 2 :c 3) inc)))))
  (is (= [:c :a :b] (vec (keys (zipmap (keys {:c 3 :a 1 :b 2}) (vals {:c 3 :a 1 :b 2}))))))
  (is (= [:c :a] (vec (keys (select-keys {:a 1 :b 2 :c 3} [:c :a])))))
  (is (= [:c :a :b] (vec (keys (frequencies [:c :a :b :a])))))
  (is (= [:c :a :b] (vec (keys (group-by identity [:c :a :b :a])))))
  (is (= [:b :a] (vec (keys (assoc nil :b 1 :a 2))))))

(deftest fu11-transients
  (is (= [:c :b] (vec (keys (persistent! (dissoc! (transient {:a 1 :b 2 :c 3}) :a))))))
  (is (= [:c :a :b] (vec (keys (persistent! (transient {:c 3 :a 1 :b 2}))))))
  (is (= [:z :y :x] (vec (keys (persistent! (-> (transient {}) (assoc! :z 1) (assoc! :y 2) (assoc! :x 3))))))))

(deftest fu11-seq-view
  (let [s (seq {:c 3 :a 1 :b 2})]
    (is (= [3 2 :c :a] [(count s) (count (rest s)) (key (first s)) (key (second s))]))))

(deftest fu11-classes
  (is (= "clojure.lang.PersistentArrayMap" (.getName (class {:a 1}))))
  (is (= "clojure.lang.PersistentArrayMap" (.getName (class {}))))
  (is (= "clojure.lang.PersistentHashMap" (.getName (class (hash-map :a 1)))))
  (is (= "clojure.lang.PersistentArrayMap" (.getName (class (hash-map)))))
  (is (= "clojure.lang.PersistentArrayMap" (.getName (class (array-map :a 1)))))
  (is (= "clojure.lang.PersistentHashMap"
         (.getName (class (reduce (fn [m i] (assoc m i i)) {} (range 9))))))
  (is (= "clojure.lang.PersistentArrayMap"
         (.getName (class (apply array-map (range 20)))))))

(deftest fu11-equality-ignores-order
  (is (= {:a 1 :b 2} {:b 2 :a 1}))
  (is (= (hash {:a 1 :b 2}) (hash {:b 2 :a 1})))
  (is (= {:a 1 :b 2} (hash-map :b 2 :a 1)))
  (is (= 1 (get {[:k {:x 1 :y 2}] 1} [:k {:y 2 :x 1}]))))

;; assoc of the value a key already holds answers the map itself (program-runtime $passoc). Before (MEASURED on the b9
;; builder): a new map each time (c1903, c1904).
(deftest fu11-assoc-of-the-held-value
  (let [m {:a 1 :b 2}] (is (identical? m (assoc m :a 1))))
  (let [m (hash-map :a 1 :b 2)] (is (identical? m (assoc m :a 1))))
  (let [v [1 2] m {:a v}] (is (identical? m (assoc m :a v))))
  (let [m {:a 1}] (is (not (identical? m (assoc m :a 2)))))
  (let [m {:a 1}] (is (not (identical? m (assoc m :b 1)))))
  (let [m (sorted-map :a 1 :b 2)] (is (identical? m (assoc m :b 2)))))

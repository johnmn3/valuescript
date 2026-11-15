(ns map-wide-node-test
  "A hash map whose nodes outgrow the largest bitmap block class (10,240 B). A node keeps each inline entry's key
   bytes beside a 256-B value reference, so long keys make wide nodes: 59 string keys of 116 B (paths under a
   toolchain work directory) made a root of 15 children + 16 entries = 10,449 B, size_to_class had no class for
   it, and every assoc into that map threw (\"a map\"). A node past 10,240 B now takes a class-15 coalescing block
   (kernel hamt.vs node_class / alloc_node)."
  (:require [clojure.test :refer [deftest is testing]]))

(def wide (apply str (repeat 1000 "k")))

(defn wide-keys [n] (mapv (fn [i] (str wide i)) (range n)))

(deftest assoc-wide-keys
  (testing "every step of a build whose root passes 10,240 B"
    (let [ks (wide-keys 64)
          m (reduce (fn [m k] (assoc m k (count k))) {} ks)]
      (is (= 64 (count m)))
      (is (every? (fn [k] (= (count k) (get m k))) ks))
      (is (= m (into {} (map (fn [k] [k (count k)]) (reverse ks))))))))

(deftest transient-wide-keys
  (let [ks (wide-keys 64)
        m (persistent! (reduce (fn [t k] (assoc! t k 1)) (transient {}) ks))]
    (is (= 64 (count m)))
    (is (= 1 (get m (nth ks 63))))))

(deftest dissoc-wide-keys
  (let [ks (wide-keys 64)
        m (zipmap ks (range))
        e (reduce dissoc m ks)]
    (is (= 64 (count m)))
    (is (= 0 (count e)))
    (is (= {} e))))

(deftest set-wide-elements
  (let [ks (wide-keys 64)
        s (into #{} ks)]
    (is (= 64 (count s)))
    (is (every? (fn [k] (contains? s k)) ks))
    (is (= 63 (count (disj s (first ks)))))))

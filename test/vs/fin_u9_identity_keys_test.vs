(ns fin-u9-identity-keys-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 9 — a value with no value key (a fn, an atom, a Java array) keys a map or a set by its identity, as
;; Clojure's Object.hashCode / equals (program-runtime $ident_key). Every expectation is JVM Clojure 1.12.0's. Before
;; (MEASURED on the UP1 final collation's builder, 570ba338): such a key trapped in the kernel's key mint.

(deftest fu9-fns-as-keys
  (let [mk (fn [] (fn [x] x))]
    (is (= 2 (count (set [(mk) (mk)]))))
    (is (= 2 (count (into {} (map (fn [f] [f 1]) [(mk) (mk)])))))
    (is (= [7 3] [((mk) 7) (count (distinct [(mk) (mk) (mk)]))])))
  (let [f (fn []) g (fn []) m {f 1 g 2}]
    (is (= [1 2 2 :missing] [(get m f) (get m g) (count m) (get m (fn []) :missing)]))
    (is (= #{f g} (set (keys m))))))

(deftest fu9-atoms-and-arrays-as-keys
  (let [a (atom 1) b (atom 1)]
    (is (= 2 (count (hash-set a b))))
    (is (= :a (get {a :a b :b} a))))
  (let [x (int-array 1) y (int-array 1)]
    (is (= 2 (count #{x y})))
    (is (contains? #{x} x))))

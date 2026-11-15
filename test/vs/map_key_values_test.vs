(ns map-key-values-test
  (:require [clojure.test :refer [deftest is]]))

;; sim-fixes-3 F13b (FIXES-sf3-f13.md): a map or set used as a key missed an equal one whose VALUES were blocks built
;; apart — a float, a string the program built, a vector, a map, a set — while `=` said the two were equal. A map stores
;; each value as a 256-B reference holding the value block's offset, and the HAMT node's seal hashed that offset, so a
;; map's content SHA (the key `tkr` makes of it) followed where its values sat. The seal now folds each value by its
;; content image, as it folds a child node (kernel eve.vs _seal_kv_values).

(defn bf [] (+ 1.0 0.5))          ;; 1.5, built
(defn bv [] (vector 1))           ;; [1], built
(defn bm [] (hash-map :b 1))      ;; {:b 1}, built
(defn bs [] (str "a" "b"))        ;; "ab", built
(defn bset [] (hash-set 1))       ;; #{1}, built

(deftest a-map-key-meets-an-equal-map-whose-values-were-built-apart
  (is (= :hit (get {{:a 1.5} :hit} {:a (bf)})))
  (is (= :hit (get {{:a [1]} :hit} {:a (bv)})))
  (is (= :hit (get {{:a {:b 1}} :hit} {:a (bm)})))
  (is (= :hit (get {{:a "ab"} :hit} {:a (bs)})))
  (is (= :hit (get {{:a :k} :hit} {:a (keyword "k")})))
  (is (= :hit (get {{:a #{1}} :hit} {:a (bset)})))
  (is (= :hit (get {{:a {:b {:c 1.5}}} :hit} {:a {:b {:c (bf)}}})))
  (is (= :hit (get {{:a [1] :b 1.5} :hit} {:b (bf) :a (bv)}))))

(deftest sets-and-vectors-of-such-maps
  (is (contains? #{{:a 1.5}} {:a (bf)}))
  (is (contains? #{{:a [1]}} {:a (bv)}))
  (is (= :hit (get {[{:a 1.5}] :hit} [{:a (bf)}])))
  (is (= :hit (get {#{[1]} :hit} #{(bv)})))
  (is (= :hit (get {#{1.5} :hit} #{(bf)}))))

(deftest the-core-fns-dedupe-such-maps
  (is (= 1 (count (distinct [{:a 1.5} {:a (bf)}]))))
  (is (= {{:a [1]} 2} (frequencies [{:a [1]} {:a (bv)}])))
  (is (= 1 (count (group-by identity [{:a {:b 1}} {:a (bm)}]))))
  (is (= 1 (count (set [{:a 1.5} {:a (bf)}]))))
  (is (= 1 (count (distinct [[{:a 1.5}] [{:a (bf)}]])))))

(deftest unequal-values-stay-apart
  (is (nil? (get {{:a 1.5} :hit} {:a 2.5})))
  (is (nil? (get {{:a [1]} :hit} {:a [2]})))
  (is (nil? (get {{:a 1} :hit} {:b 1})))
  (is (not (contains? #{{:a "ab"}} {:a "ac"})))
  (is (= 2 (count (distinct [{:a 1.5} {:a 2.5}])))))

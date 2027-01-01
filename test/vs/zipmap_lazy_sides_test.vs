(ns zipmap-lazy-sides-test
  (:require [clojure.test :refer [deftest is testing]]))

(deftest a-lazy-side-frees-each-map-it-replaces
  (testing "MEASURED before: a wasm unreachable at 200,000 on pair 7b174cfe60108016"
    (let [n 300000 m (zipmap (range n) (range n))]
      (is (= n (count m)))
      (is (= [0 150000 299999] [(get m 0) (get m 150000) (get m 299999)])))))

(deftest a-lazy-side-answers-as-a-vector-side
  (is (= (zipmap [0 1 2] [:a :b :c]) (zipmap (range 3) (map identity [:a :b :c])) (zipmap (range) [:a :b :c])
         (zipmap [0 1 2] (map identity [:a :b :c]))))
  (testing "a repeated key: the last value wins and a value the caller still holds is whole"
    (let [vs (mapv (fn [i] {:i i :s (str "v" i)}) (range 200))
          m (zipmap (map (fn [i] (mod i 7)) (range 200)) vs)]
      (is (= 7 (count m)))
      (is (= {:i 199 :s "v199"} (get m (mod 199 7))))
      (is (= (range 200) (map :i vs)))
      (is (= "v0" (:s (nth vs 0))))))
  (testing "keys and values the caller holds outlive the build"
    (let [ks (map (fn [i] (str "k" i)) (range 2000)) m (zipmap ks (map vector (range 2000)))]
      (is (= "k1999" (last ks)))
      (is (= [1234] (get m "k1234")))
      (is (= 2000 (count m)))))
  (is (= {} (zipmap (map inc nil) (range))))
  (is (= {} (zipmap nil (range)))))

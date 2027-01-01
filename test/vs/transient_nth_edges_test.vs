;; nth of a transient vector past 32 and past 1,024 elements, right after each write, with and
;; without a default, at indexes that are no Long, and the receivers next to it that must keep their own answers
(ns transient-nth-edges-test
  (:require [clojure.test :refer [deftest is testing]]))
(defn thrown [f] (try (f) (catch IndexOutOfBoundsException _ :bounds) (catch ClassCastException _ :cast)
                   (catch UnsupportedOperationException _ :unsupported) (catch IllegalAccessError _ :spent)))
(deftest at-each-size
  (doseq [n [0 1 2 31 32 33 63 64 65 1023 1024 1025 1055 1056 1057 1088 1089 2100 5000]]
    (let [t (transient (vec (range n)))]
      (doseq [i [0 1 30 31 32 33 1022 1023 1024 1025 1055 1056 1057 4095 4096 4999] :when (< i n)]
        (is (= i (nth t i))) (is (= i (nth t i :d))))
      (when (pos? n) (is (= (dec n) (nth t (dec n)))))
      (doseq [i [n (inc n) (+ n 32) 100000 2147483647 -1 -2 -32 -2147483648]]
        (is (= :bounds (thrown #(nth t i))) (str n " at " i))
        (is (= :d (nth t i :d)))
        (is (nil? (nth t i nil)))
        (is (false? (nth t i false)))))))
(deftest after-each-write
  (loop [t (transient []) i 0]
    (if (< i 1100)
      (let [t (conj! t (* 3 i))]
        (when-not (and (= (* 3 i) (nth t i)) (= 0 (nth t 0)) (= (* 3 (quot i 2)) (nth t (quot i 2))) (= :d (nth t (inc i) :d))
                       (= :bounds (thrown #(nth t (inc i)))))
          (is (= i :conj!)))
        (recur t (inc i)))
      (do
        (is (= 1100 (count t)))
        (let [t (assoc! t 0 :a) t (assoc! t 31 :b) t (assoc! t 32 :c) t (assoc! t 1023 :d) t (assoc! t 1024 :e) t (assoc! t 1100 :f)]
          (is (= [:a :b :c :d :e :f] (mapv #(nth t %) [0 31 32 1023 1024 1100])))
          (is (= :bounds (thrown #(nth t 1101))))
          (let [t (pop! t)]
            (is (= :bounds (thrown #(nth t 1100))))
            (is (= :gone (nth t 1100 :gone)))
            (is (= 3297 (nth t 1099)))
            (loop [t t k 1100]
              (if (> k 0)
                (let [t (pop! t)]
                  (when-not (= :bounds (thrown #(nth t (dec k)))) (is (= k :pop!)))
                  (recur t (dec k)))
                (do (is (= :bounds (thrown #(nth t 0))))
                    (is (= :d (nth t 0 :d)))
                    (is (= :again (nth (conj! t :again) 0))))))))))))
(deftest nil-and-false-are-elements
  (let [t (transient [nil false nil])]
    (is (nil? (nth t 0))) (is (nil? (nth t 0 :d))) (is (false? (nth t 1))) (is (false? (nth t 1 :d))) (is (nil? (nth t 2 :d)))
    (let [t (assoc! t 0 0)] (is (= 0 (nth t 0))))
    (let [t (assoc! t 1 nil)] (is (nil? (nth t 1 :d))))))
(deftest other-numbers-as-indexes
  (let [t (transient (vec (range 40)))]
    (is (= 2 (nth t 2.0))) (is (= 2 (nth t 2.9))) (is (= 33 (nth t (byte 33)))) (is (= 33 (nth t (short 33))))
    (is (= 5 (nth t (int 5))))
    (is (= 2 (nth t 2.9 :d)))))
(deftest the-receivers-beside-it
  (is (nil? (nth nil 0))) (is (nil? (nth nil 5))) (is (= :d (nth nil 0 :d)))
  (is (= [1 2] (mapv #(nth [1 2] %) [0 1]))) (is (= :bounds (thrown #(nth [1 2] 2))))
  (is (= \b (nth "abc" 1))) (is (= 2 (nth (long-array [1 2]) 1))) (is (= :x (nth (object-array [:w :x]) 1)))
  (is (= 1.5 (nth (double-array [0.5 1.5]) 1))) (is (= -1 (nth (byte-array [0 -1]) 1))) (is (= 2 (nth (seq (long-array [1 2])) 1)))
  (is (= 2 (nth (rest [0 1 2]) 1))) (is (= 6 (nth (map inc (range 10)) 5)))
  (is (= :a (nth (first {:a 1}) 0))) (is (= 7 (nth (subvec (vec (range 50)) 3) 4)))
  (is (= :unsupported (thrown #(nth {:a 1} 0)))) (is (= :unsupported (thrown #(nth #{1} 0)))))
(deftest the-source-and-the-result
  (let [v (vec (range 1100)) t (transient v) t (assoc! t 1050 :new) r (nth t 1050) p (persistent! t)]
    (is (= [:new :new 1050] [r (nth p 1050) (nth v 1050)]))))
(deftest destructuring-a-transient
  (let [[a b c] (persistent! (transient [1 2]))] (is (= [1 2 nil] [a b c]))))
(println "TEST-END transient-nth-edges-test")

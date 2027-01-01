;; assoc! of a transient vector at an INT32 index stores by the index the door has. The edges of
;; that arm: each size and position, index = count, past it, indexes that are no int, other receivers, freed values
(ns vec-assoc-edges-test
  (:require [clojure.test :refer [deftest is testing]]))
(defn thrown [f] (try (f) (catch IndexOutOfBoundsException _ :bounds) (catch ClassCastException _ :cast)
                   (catch IllegalArgumentException _ :arg) (catch IllegalAccessError _ :spent)))
(deftest every-position-of-each-size
  (doseq [n [1 2 5 31 32 33 64 65 1023 1024 1025 1057]]
    (let [v (vec (range n))
          r (persistent! (loop [i 0 t (transient v)] (if (< i n) (recur (inc i) (assoc! t i (- i))) t)))
          s (loop [i 0 w v] (if (< i n) (recur (inc i) (assoc w i (str i))) w))]
      (is (= (mapv - (range n)) r)) (is (= (mapv str (range n)) s)) (is (= (vec (range n)) v)))))
(deftest at-the-count-and-past-it
  (doseq [n [0 1 31 32 33 1024 1056]]
    (let [t (assoc! (transient (vec (range n))) n :end)]
      (is (= (inc n) (count t))) (is (= :bounds (thrown #(assoc! t (+ n 2) 1)))) (is (= :bounds (thrown #(assoc! t -1 1))))
      (is (= (conj (vec (range n)) :end) (persistent! t))))
    (is (= :bounds (thrown #(assoc (vec (range n)) (inc n) 1))))))
(defn throws? [f] (try (f) false (catch Throwable _ true)))
(deftest indexes-that-are-no-int
  ;; the JVM raises IllegalArgumentException; the shipped pair another class for some, which no draft here touches
  (let [v (vec (range 40))]
    (doseq [k [:k "0" nil]] (is (throws? #(assoc v k 1))) (is (throws? #(assoc! (transient v) k 1))))
    (is (= :x (nth (persistent! (assoc! (transient v) (int 7) :x)) 7)))))
(deftest each-kind-of-value
  (let [xs [nil false true 0 -1 65535 65536 1.0 -0.0 1N 1/2 "" "a" \a :k 'q [1] [] {} {:a 1} #{1} (range 3) 9223372036854775807]
        r (loop [i 0 t (transient (vec (repeat 40 :old)))] (if (< i 400) (recur (inc i) (assoc! t (rem i 40) (nth xs (rem i (count xs))))) (persistent! t)))]
    (doseq [p (range 40)]
      (let [x (nth xs (rem (+ 360 p) (count xs)))] (is (= x (nth r p))) (is (= (class x) (class (nth r p))))))))
(deftest the-same-value-stored-again
  (let [a [1 2] t (transient (vec (repeat 40 a)))
        t (loop [i 0 t t] (if (< i 200) (recur (inc i) (assoc! t (rem i 40) a)) t)) p (persistent! t)]
    (is (every? #(identical? a %) p)) (is (= [1 2] a))))
(deftest a-slot-stored-with-its-own-value-changed
  (is (= (mapv (fn [i] [i 25]) (range 40))
         (loop [i 0 v (mapv (fn [i] [i 0]) (range 40))] (if (< i 1000) (recur (inc i) (let [j (rem i 40) [a b] (nth v j)] (assoc v j [a (inc b)]))) v)))))
(deftest between-conj-and-pop
  (let [[t m] (loop [i 0 t (transient []) m []]
                (if (< i 3000)
                  (let [n (count m)]
                    (case (int (rem i 5))
                      (0 1 2) (recur (inc i) (conj! t i) (conj m i))
                      3 (recur (inc i) (assoc! t (rem (* i 7) n) (str i)) (assoc m (rem (* i 7) n) (str i)))
                      4 (recur (inc i) (pop! t) (pop m))))
                  [t m]))]
    (is (= 1200 (count t))) (is (= m (persistent! t)))))
(deftest several-pairs-and-other-receivers
  (is (= [:a 1 :c] (persistent! (assoc! (transient [0 1 2]) 0 :a 2 :c))))
  (is (= {:a 2 0 1} (persistent! (assoc! (transient {:a 1}) :a 2 0 1))))
  (is (= {0 :x} (assoc nil 0 :x))) (is (= {0 :x} (assoc {} 0 :x))) (is (= [9] (assoc [] 0 9)))
  (is (= [0 9 2] (vec (assoc (subvec [5 0 1 2] 1) 1 9))))
  (is (= :cast (thrown #(assoc! [1 2] 0 1))))
  (is (= :cast (thrown #(assoc '(1 2) 0 1)))))
(deftest metadata-stays
  (is (= {:m 1} (meta (loop [i 0 v (with-meta (vec (range 40)) {:m 1})] (if (< i 100) (recur (inc i) (assoc v (rem i 40) i)) v))))))
(deftest a-spent-one-is-refused
  (let [t (transient (vec (range 40)))] (persistent! t)
    (is (= :spent (thrown #(assoc! t 0 1)))) (is (= :spent (thrown #(assoc! t 40 1))))))
(println "TEST-END vec-assoc-edges-test")

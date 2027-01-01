(ns conj-reduce-test
  (:require [clojure.test :refer [deftest is testing]]))
;; (reduce conj INIT SRC) at a written site, against the same call through a var, which the compiler leaves alone
(def r0 reduce)
(defn ans [f] (try (let [v (f)] [(pr-str v) (pr-str (meta v)) (vector? v) (set? v) (map? v) (list? v)]) (catch Throwable e [(str (class e)) (.getMessage e)])))
(defn boom [at] (fn [x] (if (= x at) (throw (ex-info (str "boom " at) {:at x})) (* x 3))))
(def sizes [0 1 2 3 5 31 32 33 63 64 65 117 118 200 1100])
(def inits [[] [1 2] (vec (range 40)) (vec (range 3000)) (with-meta [] {:a 1}) (with-meta [7] {:a 1}) #{} #{1 2} (with-meta #{3} {:s 1}) (sorted-set 5) () (list 9 8) nil])
(deftest plain-sources
  (doseq [n sizes i inits]
    (let [v (vec (range n)) l (doall (map identity v))]
      (is (= (ans #(reduce conj i v)) (ans #(r0 conj i v))))
      (is (= (ans #(reduce conj i l)) (ans #(r0 conj i l))))
      (is (= (ans #(reduce conj i (range n))) (ans #(r0 conj i (range n))))))))
(deftest staged-sources
  (doseq [n sizes i inits]
    (let [v (vec (range n))]
      (is (= (ans #(reduce conj i (map inc v))) (ans #(r0 conj i (map inc v)))))
      (is (= (ans #(reduce conj i (filter odd? (map inc v)))) (ans #(r0 conj i (filter odd? (map inc v))))))
      (is (= (ans #(reduce conj i (keep (fn [x] (if (even? x) nil (str x))) v))) (ans #(r0 conj i (keep (fn [x] (if (even? x) nil (str x))) v))))))))
(deftest nil-and-nested-items
  (is (= [nil nil 1] (reduce conj [] [nil nil 1])))
  (is (= [[1 2] #{3} {:a 1}] (reduce conj [] [[1 2] #{3} {:a 1}])))
  (is (= [nil false] (reduce conj [] (map (fn [x] (if (= x 0) nil false)) [0 1]))))
  (is (= [] (reduce conj [] nil)))
  (is (= [\a \b] (reduce conj [] "ab")))
  (is (= #{[:a 1]} (reduce conj #{} {:a 1}))))
(deftest onto-maps
  (doseq [n [0 1 9 64 200 1100]]
    (let [ps (mapv (fn [i] [(rem i 90) i]) (range n))]
      (is (= (r0 conj {} ps) (reduce conj {} ps)))
      (is (= (r0 conj {:a 1} (map (fn [p] [(nth p 0) (inc (nth p 1))]) ps)) (reduce conj {:a 1} (map (fn [p] [(nth p 0) (inc (nth p 1))]) ps))))))
  (is (= {:a 1 :b 2} (reduce conj {} [{:a 1} nil {:b 2}]))))
(deftest what-throws
  (doseq [n [5 64 200 1100] at [0 4 63 64 150 1000]]
    (let [v (vec (range n))]
      (is (= (ans #(reduce conj [] (map (boom at) v))) (ans #(r0 conj [] (map (boom at) v)))))
      (is (= (ans #(reduce conj [1] (map (boom at) v))) (ans #(r0 conj [1] (map (boom at) v)))))
      (is (= (ans #(reduce conj #{} (map (boom at) v))) (ans #(r0 conj #{} (map (boom at) v))))))))
(deftest init-is-not-written
  (let [i (vec (range 40)) s #{1 2}]
    (reduce conj i (map inc (vec (range 1000)))) (reduce conj s (vec (range 1000)))
    (is (= (range 40) i)) (is (= #{1 2} s))))
(deftest no-init-and-a-shadowed-conj
  (is (= (r0 conj [[1] 2 3]) (reduce conj [[1] 2 3])))
  (let [conj (fn [a x] (+ a x))] (is (= 6 (reduce conj 0 [1 2 3]))))
  (let [into (fn [& _] :no)] (is (= [1 2 3] (reduce conj [] [1 2 3])))))
(deftest stages-that-read-locals
  (doseq [n [0 3 64 200 1100] k [1 -2] i [[] [9] #{} ()]]
    (let [v (vec (range n)) add (fn [x] (+ x k)) m {:k k}]
      (is (= (ans #(reduce conj i (map (fn [x] (+ x k)) v))) (ans #(r0 conj i (map (fn [x] (+ x k)) v)))))
      (is (= (ans #(reduce conj i (map add (range n)))) (ans #(r0 conj i (map add (range n))))))
      (is (= (ans #(reduce conj i (remove (fn [x] (= 0 (rem x 3))) (map (fn [x] (* (:k m) x)) v)))) (ans #(r0 conj i (remove (fn [x] (= 0 (rem x 3))) (map (fn [x] (* (:k m) x)) v)))))))))
(defn slow [x] (loop [j 0 a x] (if (< j 1000) (recur (inc j) (rem (+ (* a 31) j) 1000003)) a)))
(deftest costly-stages-that-split
  (doseq [n [64 200 600]]
    (let [v (vec (range n))]
      (is (= (r0 conj [] (map slow v)) (reduce conj [] (map slow v))))
      (is (= (r0 conj (vec (range 90)) (filter odd? (map slow v))) (reduce conj (vec (range 90)) (filter odd? (map slow v)))))
      (is (= (r0 conj #{} (map slow v)) (reduce conj #{} (map slow v)))))))
(deftest inits-of-other-kinds
  (is (= 5 (reduce conj 5 [])))
  (is (= (ans #(r0 conj 5 [1])) (ans #(reduce conj 5 [1]))))
  (is (= [1 2 3] (loop [i 0 a [1]] (if (< i 1) (recur (inc i) (reduce conj a (map inc [1 2]))) a)))))
(deftest past-a-chunk
  (let [v (vec (range 5000))]
    (is (= (range 5000) (reduce conj [] v)))
    (is (= (range 1 5001) (reduce conj [] (map inc v))))
    (is (= (concat [7] (range 5000)) (reduce conj [7] (doall (map identity v)))))))

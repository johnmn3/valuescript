;; frequencies and group-by over inputs long enough for the automatic split (vs run, two or more processors), written plainly so
;; that each call is a split site. Every expected value is the JVM's.
(ns split-groups-test
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]))

(def sizes [0 1 116 117 118 119 235 468 469 1000 5000])
(defn m8 [x] (mod x 8))
(defn slow-freq [xs] (reduce (fn [m x] (assoc m x (inc (get m x 0)))) {} xs))
(defn slow-group [f xs] (reduce (fn [m x] (assoc m (f x) (conj (get m (f x) []) x))) {} xs))

(deftest counts
  (doseq [n sizes]
    (let [xs (mapv m8 (range n)) ds (vec (range n)) ls (apply list xs)]
      (is (= (slow-freq xs) (frequencies xs)))
      (is (= (slow-freq ds) (frequencies ds)))
      (is (= (slow-freq ls) (frequencies ls)))
      (is (= (slow-freq (range n)) (frequencies (range n))))
      (is (= (slow-freq (mapv #(quot % 3) ds)) (frequencies (map #(quot % 3) ds))))
      (is (= (slow-freq (filterv odd? xs)) (frequencies (filter odd? xs))))
      (is (= {} (frequencies (filter neg? xs))))
      (is (= n (reduce + 0 (vals (frequencies (map str ds)))))))))

(deftest groups
  (doseq [n sizes]
    (let [ds (vec (range n)) ls (apply list ds)]
      (is (= (slow-group m8 ds) (group-by m8 ds)))
      (is (= (slow-group identity ds) (group-by identity ds)))
      (is (= (slow-group #(quot % 100) ds) (group-by #(quot % 100) ds)))
      (is (= (slow-group #(quot % 2) ds) (group-by #(quot % 2) ds)))
      (is (= (slow-group m8 ls) (group-by m8 ls)))
      (is (= (slow-group m8 (range n)) (group-by m8 (range n))))
      (is (= (slow-group even? (mapv inc ds)) (group-by even? (map inc ds))))
      (is (= (slow-group m8 (filterv #(> % 200) ds)) (group-by m8 (filter #(> % 200) ds))))
      (is (= (slow-group str (mapv m8 ds)) (group-by str (map m8 ds))))
      (is (every? vector? (vals (group-by m8 ds)))))))

(deftest keys-and-values
  (let [ks ["a" 'a :a \a 1 -7 70000 2.5 nil true false [1 2] #{1} {:a 1} "" 1/3]
        xs (vec (take 1000 (cycle ks)))]
    (is (= (slow-freq xs) (frequencies xs) (frequencies (map identity xs))))
    (is (= (slow-group identity xs) (group-by identity xs)))
    (is (= (slow-group nil? xs) (group-by nil? xs)))
    (is (= {nil xs} (group-by (constantly nil) xs))))
  (let [recs (mapv (fn [i] {:id i :kind (nth [:x :y :z] (mod i 3)) :name (str "n" i)}) (range 1000)) g (group-by :kind recs)]
    (is (= {:x 334 :y 333 :z 333} (update-vals g count)))
    (is (= [0 3 6 9] (map :id (take 4 (:x g)))))
    (is (= recs (sort-by :id (mapcat val g))))
    (is (= {:more 1} (peek (conj (:y g) {:more 1}))))
    (is (= 334 (count (:x g))))))

(defn thrown [f] (try (f) :none (catch Exception e (ex-message e))))
(deftest a-throw-is-the-written-forms
  (is (= "at 700" (thrown (fn [] (group-by (fn [x] (if (= x 700) (throw (ex-info "at 700" {})) (mod x 5))) (vec (range 1000)))))))
  (is (= "at 3" (thrown (fn [] (group-by (fn [x] (if (> x 2) (throw (ex-info (str "at " x) {})) x)) (vec (range 1000)))))))
  (is (= "bad 9" (thrown (fn [] (frequencies (map (fn [x] (if (= x 9) (throw (ex-info "bad 9" {})) x)) (vec (range 1000)))))))))

(deftest lines-of-text
  (let [t (str/join "\n" (map #(str "k" (mod % 11)) (range 3000)))]
    (is (= (slow-freq (map #(str "k" (mod % 11)) (range 3000))) (frequencies (str/split-lines t)) (frequencies (str/split t #"\n"))))
    (is (= {2 2728 3 272} (update-vals (group-by count (str/split-lines t)) count) (frequencies (map count (str/split-lines t))))))
  (let [w (vec (take 2000 (cycle ["the" "cat" "sat" "on" "the" "mat"])))]
    (is (= {"the" 667 "cat" 334 "sat" 333 "on" 333 "mat" 333} (frequencies w)))
    (is (= {3 1667 2 333} (update-vals (group-by count w) count)))))

;; every length around the place where group-by goes over from the plain map to its builders
(deftest groups-of-few
  (doseq [n (range 0 71)]
    (let [ds (vec (range n)) calls (atom [])]
      (is (= (slow-group identity ds) (group-by identity ds)))
      (is (= (slow-group m8 ds) (group-by m8 ds)))
      (is (= (keys (slow-group m8 ds)) (keys (group-by m8 ds))) "the keys come in the order they were met")
      (is (= (slow-group #(if (even? %) nil %) ds) (group-by #(if (even? %) nil %) ds)))
      (is (= (slow-group #(quot % 9) ds) (group-by #(quot % 9) (apply list ds))))
      (is (= (slow-group str ds) (group-by str (map identity ds))))
      (is (every? vector? (vals (group-by m8 ds))))
      (group-by (fn [x] (swap! calls conj x) (m8 x)) ds)
      (is (= ds @calls) "f is asked once for each item, in order")
      (is (= (if (< 20 n) "at 20" :none) (thrown (fn [] (group-by (fn [x] (if (= x 20) (throw (ex-info "at 20" {})) x)) ds) :none))))
      (is (= n (count (reduce into [] (vals (group-by m8 ds)))))))))

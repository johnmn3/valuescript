;; The library functions that build a map, a set or a vector item by item. Every expected value is the JVM's.
(ns in-place-test
  (:require [clojure.test :refer [deftest is]]))

(def sizes [0 1 2 3 4 5 8 9 31 32 33 100 1100])
(defn pairs [n] (mapv (fn [i] [i (str i)]) (range n)))
(defn slow-map [ps] (reduce (fn [m [k v]] (assoc m k v)) {} ps))
(def ks ["a" 'a :a \a 1 -7 70000 2.5 nil true false [1 2] #{1} {:a 1} "" 1/3])
(defn why [f] (try (f) :fine (catch ClassCastException e :cast) (catch IllegalArgumentException e :arg) (catch Exception e :other)))

(deftest into-a-map
  (doseq [n sizes to [{} {:z 1} (slow-map (pairs 5)) (slow-map (pairs 40))]]
    (let [ps (pairs n) old to r (into to ps)]
      (is (= (reduce (fn [m [k v]] (assoc m k v)) to ps) r))
      (is (= r (into to (apply list ps)) (into to (map identity ps)) (into to (slow-map ps))))
      (is (= old to))
      (is (= (count r) (count (set (concat (keys to) (range n))))))
      (is (map? (assoc r :more 1)))))
  (is (= {1 3} (into {} [[1 2] [1 3]])))
  (is (= {1 2 3 4 5 6} (into {} [[1 2] {3 4} nil (first {5 6})])))
  (is (= {:a 1 :b 2 :c 3 :d 4} (into {:a 1} [{:b 2 :c 3} {:d 4}])))
  (is (= '([:a 1]) (into nil {:a 1})))
  (is (= [:arg :arg] [(why #(into {} [1 2 3])) (why #(into {} [[1 2] [3 4] [5 6 7]]))]))
  (is (= {:m 1} (meta (into (with-meta {} {:m 1}) (pairs 5)))))
  (is (= {:m 1} (meta (into (with-meta {} {:m 1}) (pairs 1)))))
  (is (nil? (meta (into {} (with-meta (pairs 5) {:m 1}))))))

(deftest into-a-set
  (doseq [n sizes to [#{} #{:z} (set (range 5))]]
    (let [r (into to (range n))]
      (is (= (reduce conj to (range n)) r))
      (is (= r (into to (apply list (range n))) (into to (set (range n)))))
      (is (contains? (conj r :more) :more))
      (is (= (count r) (count (distinct (concat to (range n))))))))
  (is (= #{\a \b \c} (into #{} "abcabcabc")))
  (is (= {:m 1} (meta (into (with-meta #{} {:m 1}) (range 5)))))
  (is (= #{nil false 1} (into #{} [nil false 1 nil false]))))

(deftest into-a-vector-and-others
  (doseq [n sizes to [[] [:z] (vec (range 40)) (vec (range 1000))]]
    (let [r (into to (range n))]
      (is (= (concat to (range n)) r))
      (is (vector? r))
      (is (= (count r) (+ (count to) n)))
      (is (= (conj r :more) (concat to (range n) [:more])))
      (is (= r (into to (apply list (range n)))))))
  (is (= (range 3000) (reduce into [] (partition-all 7 (range 3000)))))
  (is (= [[1 2]] (into [] {1 2})))
  (is (= [\a \b] (into [] "ab")))
  (is (= [nil nil] (into [] [nil nil])))
  (is (= [1 2 3 4 5] (into (subvec [0 1 2] 1) [3 4 5])))
  (is (= {:m 1} (meta (into (with-meta [] {:m 1}) [1 2 3]))))
  (is (vector? (first (into {} [[1 2]]))))
  (is (= '(4 3 2 1) (into '(1) [2 3 4])))
  (is (= [1 2 3 4 5] (seq (into (sorted-set 5 1) [4 2 3 3]))))
  (is (= [[1 :a] [2 :b] [3 :c] [4 :d]] (seq (into (sorted-map 4 :d) [[2 :b] [1 :a] [3 :c]]))))
  (is (= [2 3 4 5] (into [] (map inc) [1 2 3 4]))))

(defrecord R [a b])
(deftest merges
  (doseq [n sizes m sizes]
    (let [x (slow-map (pairs n)) y (slow-map (map (fn [i] [(+ i 3) :new]) (range m))) x2 (into {} x)]
      (is (= (reduce (fn [a [k v]] (assoc a k v)) x y) (merge x y)))
      (is (= x x2))))
  (is (= {:a 1 :b 2 :c 3 :d 4 :e 5} (merge {:a 0} nil {:a 1 :b 2} {:c 3 :d 4 :e 5})))
  (is (= [nil {} {:a 1}] [(merge) (merge {} nil) (merge nil {:a 1})]))
  (is (= {:a nil :b false :c 1 :d 2} (merge {:a 1 :b 1} {:a nil :b false :c 1 :d 2})))
  (let [m (slow-map (pairs 9))] (is (identical? m (merge m m))) (is (identical? m (merge m (select-keys m [1 2 3 4 5])))))
  (is (= {:m 1} (meta (merge (with-meta {:a 1} {:m 1}) (with-meta (slow-map (pairs 6)) {:m 2})))))
  (is (instance? R (merge (->R 1 2) {:a 3 :c 4 :d 5 :e 6})))
  (is (= [3 2 4] ((juxt :a :b :c) (merge (->R 1 2) {:a 3 :c 4 :d 5 :e 6}))))
  (is (= {:a 1 :b 2 :c 9} (merge {:c 9} (->R 1 2))))
  (is (= [[1 :x] [2 :b] [3 :c] [4 :d] [5 :e]] (seq (merge (sorted-map 5 :e 1 :a) {1 :x 2 :b 3 :c 4 :d}))))
  (is (= {:a 5 :b 2 :c 3} (merge-with + {:a 1 :b 2} {:a 4 :c 3}))))

(deftest selections
  (doseq [n sizes]
    (let [m (slow-map (pairs 40)) r (select-keys m (range n))]
      (is (= (reduce (fn [a k] (if (contains? m k) (assoc a k (m k)) a)) {} (range n)) r))
      (is (= r (select-keys m (apply list (range n))) (select-keys m (set (range n)))))))
  (let [m (zipmap ks (range))]
    (is (= m (select-keys m ks)))
    (doseq [k ks] (is (= {k (m k)} (select-keys m [k])) (pr-str k)) (is (= {k (m k)} (select-keys m [k :none k])) (pr-str k))))
  (is (= {:a nil :b false} (select-keys {:a nil :b false :c 1} [:a :b :x])))
  (is (= [{} {} {}] [(select-keys nil [:a :b]) (select-keys {:a 1} nil) (select-keys {:a 1} [])]))
  (is (= {:m 1} (meta (select-keys (with-meta {:a 1 :b 2 :c 3} {:m 1}) [:a :b]))))
  (is (= {0 :x 2 :z} (select-keys [:x :y :z] [0 2 5])))
  (is (= {1 :a 3 :c} (select-keys (sorted-map 1 :a 2 :b 3 :c) [3 1 9])))
  (is (= {:a 1 :b 2} (select-keys (->R 1 2) [:a :b :c]))))

(deftest counts-and-groups
  (doseq [n sizes]
    (let [xs (map #(mod (* 7 %) 13) (range n))]
      (is (= (reduce (fn [m x] (assoc m x (inc (get m x 0)))) {} xs) (frequencies xs) (frequencies (vec xs))))
      (is (= (reduce (fn [m x] (assoc m (mod x 4) (conj (get m (mod x 4) []) x))) {} xs) (group-by #(mod % 4) xs)))
      (is (= (reduce (fn [m x] (assoc m x [x])) {} (range n)) (group-by identity (range n))))))
  (is (= (zipmap ks (repeat 2)) (frequencies (concat ks (reverse ks)))))
  (is (= (zipmap ks (map #(vector % %) ks)) (group-by identity (concat ks ks))))
  (is (= {nil 2 false 1} (frequencies [nil false nil])))
  (is (= [{} {} {} {}] [(frequencies nil) (frequencies []) (group-by inc nil) (group-by inc [])]))
  (is (= {\a 2 \b 1} (frequencies "aba")))
  (is (= {1 1 2 1} (frequencies #{1 2})))
  (is (= {[:a 1] 1} (frequencies {:a 1})))
  (is (every? vector? (vals (group-by odd? (range 9)))))
  (is (= {true [1 3 :x] false [0 2]} (update (group-by odd? (range 4)) true conj :x)))
  (is (= {:n 1} (meta (first (get (group-by identity [(with-meta 'a {:n 1}) 'a]) 'a)))))
  (is (= {0 {0 [0 6 12] 1 [3 9]} 1 {0 [4 10] 1 [1 7]} 2 {0 [2 8] 1 [5 11]}}
         (into {} (map (fn [[k v]] [k (group-by #(mod % 2) v)])) (group-by #(mod % 3) (range 13)))))
  (is (= "stop" (try (group-by (fn [x] (if (= x 5) (throw (ex-info "stop" {})) x)) (range 9)) (catch Exception e (ex-message e))))))

(deftest updated
  (doseq [n sizes]
    (let [m (slow-map (map (fn [i] [i i]) (range n)))]
      (is (= (slow-map (map (fn [i] [i (inc i)]) (range n))) (update-vals m inc)))
      (is (= (slow-map (map (fn [i] [(inc i) i]) (range n))) (update-keys m inc)))
      (is (= (min n 3) (count (update-keys m #(mod % 3)))))
      (is (= m (slow-map (map (fn [i] [i i]) (range n)))))))
  (is (= {:m 1} (meta (update-vals (with-meta {:a 1} {:m 1}) inc))))
  (is (= [{} {}] [(update-vals nil inc) (update-keys {} inc)]))
  (is (= {:a 2 :b 3} (update-vals (->R 1 2) inc)))
  (is (= {1 2 3 4} (update-vals (sorted-map 1 1 3 3) inc)))
  (is (= {:a nil :b nil} (update-vals {:a 1 :b 2} (constantly nil)))))

(deftest results-are-independent
  (let [m (into {} (pairs 50)) a (assoc m :x 1) b (dissoc m 3) c (into m [[:p 1] [:q 2] [:r 3]])]
    (is (= [50 51 49 53] (map count [m a b c])))
    (is (= "3" (m 3) (a 3) (c 3)))
    (is (= [nil 1] [(b 3) (a :x)])))
  (let [r (atom {})]
    (dotimes [i 60] (swap! r (fn [m] (into (merge m {i i (+ 100 i) i (+ 200 i) i (+ 300 i) i}) (frequencies [i i])))))
    (is (= 240 (count @r)))
    (is (= [2 2 5 5] (map @r [0 59 105 305])))))

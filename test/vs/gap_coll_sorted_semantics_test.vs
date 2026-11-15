;; gap_coll_sorted_semantics_test.vs — L08 regression net for the sorted collections' ordered index.
;;
;; The index the work adds to every populated sorted root (program_runtime.vs sx_*) is read by `get`, `contains?`,
;; `find`, `assoc`, `dissoc`, `conj`, `disj`, `seq`, `keys`, `vals`, `rseq`, `subseq`, `rsubseq`, `with-meta`, `empty` and
;; the transient writes. Every assertion here is Clojure's contract (clojure.lang.PersistentTreeMap / PersistentTreeSet)
;; and held on the builder before the index existed — a failure after it names a row that lost a key, kept a stale one,
;; or ordered by the wrong comparator. The gap_coll_c* files pin the index's own contracts (cost, stored key, class).
(ns gap-coll-sorted-semantics-test
  (:require [clojure.test :refer [deftest is testing]]))

(def shuffled [17 3 42 8 25 1 33 12 29 5 38 21 9 46 14 30 2 40 19 27 6 35 11 23 44 15 31 4 37 20])

(deftest default-sorted-map-orders-and-answers
  (let [m (reduce (fn [m k] (assoc m k (* 2 k))) (sorted-map) shuffled)]
    (is (= (sort shuffled) (keys m)))
    (is (= (map #(* 2 %) (sort shuffled)) (vals m)))
    (is (= (count shuffled) (count m)))
    (is (= 34 (get m 17)))
    (is (= nil (get m 18)))
    (is (= :nf (get m 18 :nf)))
    (is (true? (contains? m 46)))
    (is (false? (contains? m 47)))
    (is (= [8 16] (find m 8)))
    (is (nil? (find m 7)))
    (is (= (reverse (sort shuffled)) (map key (rseq m))))
    (is (= [[1 2] [2 4]] (take 2 (seq m))))))

(deftest default-sorted-map-dissoc-and-replace
  (let [m (reduce (fn [m k] (assoc m k k)) (sorted-map) shuffled)
        m2 (reduce dissoc m [17 3 42 99])
        m3 (assoc m 17 :seventeen)]
    (is (= (count shuffled) (count m)) "the source is untouched")
    (is (= (- (count shuffled) 3) (count m2)))
    (is (= (remove #{17 3 42} (sort shuffled)) (keys m2)))
    (is (nil? (get m2 17)))
    (is (= :seventeen (get m3 17)))
    (is (= (sort shuffled) (keys m3)))
    (is (= (count shuffled) (count m3)))
    (is (= {} (reduce dissoc m shuffled)))
    (is (= 0 (count (reduce dissoc m shuffled))))))

(deftest default-sorted-set-conj-disj
  (let [s (reduce conj (sorted-set) shuffled)
        s2 (disj s 17 3 99)]
    (is (= (sort shuffled) (vec s)))
    (is (= (sort shuffled) (seq s)))
    (is (= (reverse (sort shuffled)) (rseq s)))
    (is (true? (contains? s 8)))
    (is (= 8 (s 8)))
    (is (nil? (s 7)))
    (is (= (- (count shuffled) 2) (count s2)))
    (is (= (remove #{17 3} (sort shuffled)) (vec s2)))
    (is (= (sort shuffled) (vec (conj s 17))) "conj of a member is the set")
    (is (= (vec (sort (conj shuffled 100))) (vec (conj s 100))))))

(deftest subseq-and-rsubseq-by-rank
  (let [m (reduce (fn [m k] (assoc m k k)) (sorted-map) (range 0 100 3))
        s (into (sorted-set) (range 0 100 3))]
    (is (= [30 33 36] (map key (take 3 (subseq m >= 30)))))
    (is (= [33 36 39] (map key (take 3 (subseq m > 30)))))
    (is (= [33 36] (take 2 (map key (subseq m >= 31)))))
    (is (= [0 3 6] (map key (subseq m <= 6))))
    (is (= [0 3] (map key (subseq m < 6))))
    (is (= [3 6 9] (map key (subseq m > 0 <= 9))))
    (is (= [30 27 24] (map key (take 3 (rsubseq m <= 30)))))
    (is (= [27 24 21] (map key (take 3 (rsubseq m < 30)))))
    (is (= [30 27] (take 2 (map key (rsubseq m <= 31)))))
    (is (= [99 96] (map key (rsubseq m >= 96))))
    (is (= [12 9 6] (map key (rsubseq m > 3 < 15))))
    (is (empty? (subseq m > 99)))
    (is (empty? (rsubseq m < 0)))
    (is (= [96 99] (subseq s >= 96)))
    (is (= [9 6 3 0] (rsubseq s <= 9)))))

(deftest comparator-sorted-map-and-set-order
  (let [m (assoc (sorted-map-by > 3 "3" 1 "1" 4 "4" 1 "1" 5 "5" 9 "9" 2 "2" 6 "6") 1 "1")
        s (sorted-set-by (fn [a b] (compare b a)) 3 1 4 1 5 9 2 6)
        by-len (sorted-map-by (fn [a b] (compare (count a) (count b))) "ccc" 3 "a" 1 "bb" 2)]
    (is (= [9 6 5 4 3 2 1] (keys m)))
    (is (= ["9" "6" "5" "4" "3" "2" "1"] (vals m)))
    (is (= [1 2 3 4 5 6 9] (map key (rseq m))))
    (is (= [9 6 5 4 3 2 1] (vec s)))
    (is (= ["a" "bb" "ccc"] (keys by-len)))
    (is (= 2 (get by-len "zz")))
    (is (= ["a" "bb" "ccc"] (keys (assoc by-len "yy" 22))) "a comparator-equal key replaces, the stored key stays")
    (is (= [["a" 1] ["bb" 22] ["ccc" 3]] (seq (assoc by-len "yy" 22))))
    (is (= ["a" "ccc"] (keys (dissoc by-len "xx"))))
    (is (= [4 3 2] (map key (take 3 (subseq m >= 4)))) "subseq in the comparator's own order: >= 4 under > is 4 and what follows it")))

(deftest metadata-and-empty-keep-the-comparator
  (let [m (with-meta (sorted-map-by > 1 :a 3 :c 2 :b) {:tag :m})
        m2 (assoc m 5 :e)
        s (with-meta (sorted-set 3 1 2) {:tag :s})
        s2 (conj s 0)]
    (is (= [3 2 1] (keys m)))
    (is (= {:tag :m} (meta m)))
    (is (= [5 3 2 1] (keys m2)))
    (is (= {:tag :m} (meta m2)) "a write carries the metadata")
    (is (= {:tag :s} (meta s2)))
    (is (= [0 1 2 3] (vec s2)))
    (is (= [3 2 1] (keys (with-meta m {:tag :n}))) "with-meta keeps the comparator")
    (is (= {:tag :n} (meta (with-meta m {:tag :n}))))
    (is (empty? (keys (empty m))))
    (is (nil? (seq (empty s))))
    (is (= [2 1 0] (vec (conj (conj (conj (empty (sorted-set-by > 1)) 0) 1) 2))))))

(deftest transients-round-trip-order-and-contents
  (let [t (reduce (fn [t k] (assoc! t k (str k))) (transient (sorted-map)) shuffled)
        p (persistent! t)
        t2 (transient p)
        t3 (dissoc! (assoc! t2 100 "100") 17)
        p2 (persistent! t3)
        ts (loop [t (transient (sorted-set-by >)) ks shuffled]
             (if (seq ks) (recur (conj! t (first ks)) (rest ks)) t))
        ps (persistent! ts)]
    (is (= (sort shuffled) (keys p)))
    (is (= "17" (get p 17)))
    (is (= (count shuffled) (count p)))
    (is (= (concat (remove #{17} (sort shuffled)) [100]) (keys p2)))
    (is (= (count shuffled) (count p)) "the source of a transient is untouched")
    (is (= (sort shuffled) (keys p)))
    (is (= (reverse (sort shuffled)) (vec ps)))
    (is (true? (contains? ps 42)))
    (is (= (sort shuffled) (keys (persistent! (reduce (fn [t k] (assoc! t k k)) (transient (sorted-map)) (reverse shuffled))))))))

(deftest sorted-collections-compose-with-the-library
  (let [m (into (sorted-map) (map (fn [k] [k (inc k)]) shuffled))
        merged (merge m {100 :a 1 :one})
        ks (select-keys m [1 2 3 999])
        upd (update m 5 inc)
        nested (assoc-in (sorted-map) [:a :b] 1)]
    (is (= (sort shuffled) (keys m)))
    (is (= 18 (get m 17)))
    (is (= (concat (sort shuffled) [100]) (keys merged)))
    (is (= :one (get merged 1)))
    (is (= {1 2 2 3 3 4} ks))
    (is (= 7 (get upd 5)))
    (is (= {:a {:b 1}} nested))
    (is (= (sort shuffled) (keys (into (sorted-map) (zipmap shuffled shuffled)))))
    (is (= (sort (distinct (concat shuffled [1 2 3 99]))) (seq (into (sorted-set) (concat shuffled [1 2 3 99])))))
    (is (= [1 2 3] (seq (apply sorted-set [3 2 1 2 3]))))
    (is (= [[1 :a] [2 :b]] (seq (apply sorted-map [2 :b 1 :a]))))))

(deftest mixed-number-and-nil-and-string-keys
  (let [m (sorted-map 3 :c 1 :a 2.5 :x 2 :b)
        s (sorted-set "pear" "apple" "fig")
        n (sorted-map nil :nil 1 :one)
        k (sorted-map :b 2 :a 1 :c 3)]
    (is (= [1 2 2.5 3] (keys m)))
    (is (= :a (get m 1.0)))
    (is (= :x (get m 2.5)))
    (is (true? (contains? m 3.0)))
    (is (= [1 2 3] (keys (dissoc m 2.5))))
    (is (= [1 2 2.5 3 10] (keys (assoc m 10 :t))))
    (is (= ["apple" "fig" "pear"] (vec s)))
    (is (= ["fig" "pear"] (vec (disj s "apple"))))
    (is (= [nil 1] (keys n)))
    (is (= :nil (get n nil)))
    (is (true? (contains? n nil)))
    (is (= [:a :b :c] (keys k)))
    (is (= [:a :b :c :d] (keys (assoc k :d 4))))
    (is (= [:a :c] (keys (dissoc k :b))))))

(deftest a-larger-map-stays-ordered-through-churn
  (let [n 600
        order (map #(mod (* % 7919) 1009) (range n))
        m (reduce (fn [m k] (assoc m k (- k))) (sorted-map) order)
        gone (filter #(zero? (mod % 3)) (distinct order))
        m2 (reduce dissoc m gone)
        rest-keys (sort (remove (set gone) (distinct order)))]
    (is (= (sort (distinct order)) (keys m)))
    (is (= rest-keys (keys m2)))
    (is (= (count rest-keys) (count m2)))
    (is (every? #(= (- %) (get m2 %)) rest-keys))
    (is (every? #(nil? (get m2 %)) gone))
    (is (= (reverse rest-keys) (map key (rseq m2))))
    (is (= (take 5 (drop 100 rest-keys)) (map key (take 5 (subseq m2 >= (nth rest-keys 100))))))))

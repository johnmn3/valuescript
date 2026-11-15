(ns lazy-map-filter-test
  (:require [clojure.test :refer [deftest is testing]]))

;; map / filter / remove over a DELAYED seq in a LINKED PROGRAM (core.vs prog-h-hof-lzmap / prog-h-hof-lzfilter /
;; prog-h-hof-lzmap2; vs/repl/OUTPUT-CONTROL.md §11). Before: prog--map / prog--filter took the source's items whole
;; (`rt-items` -> program-runtime.wat $pitems -> $lzall), so `(first (map inc (range)))` realized `(range)` until
;; the slab's end — ~11 s, then a wasm `unreachable` — in a compiled program and at the REPL alike.
;;
;; A finite collection still takes the eager builder (a SEQ view): those results are pinned unchanged below.

(def mf-calls (atom 0))
(defn mf-counted [x] (swap! mf-calls inc) (* 10 x))

(deftest map-filter-over-infinite-seqs
  (testing "the defect's own forms"
    (is (= 1 (first (map inc (range)))))
    (is (= [0 2 4] (vec (take 3 (filter even? (range))))))
    (is (= [1 2 3 4 5] (vec (take 5 (map inc (range)))))))
  (testing "every unbounded generator, and remove"
    (is (= 1 (first (filter odd? (range)))))
    (is (= [1 3 5] (vec (take 3 (remove even? (range))))))
    (is (= 1 (first (map inc (iterate inc 0)))))
    (is (= [2 3 2 3 2] (vec (take 5 (map inc (cycle [1 2]))))))
    (is (= [7 7 7] (vec (take 3 (filter odd? (repeat 7))))))
    (is (= 10001 (nth (map inc (range)) 10000)))
    (is (= [2 4 6 8] (vec (take 4 (map inc (filter odd? (iterate inc 0))))))))
  (testing "the other lazy readers over a lazy map / filter"
    (is (= 51 (some (fn [x] (when (> x 50) x)) (map inc (range)))))
    (is (= [0 1 2] (vec (take-while (fn [x] (< x 3)) (filter (fn [x] true) (range))))))
    (is (= [100 101] (vec (take 2 (drop 99 (map inc (range))))))))
  (testing "map over two colls, one of them infinite, ends with the shorter"
    (is (= [[0 :a] [1 :b] [2 :c]] (vec (map vector (range) [:a :b :c]))))
    (is (= [[:a 0] [:b 1]] (vec (map vector [:a :b] (range)))))
    (is (= [10 12 14] (vec (take 3 (map + (range) (iterate inc 10))))))
    (is (= [[0 :a] [1 :b]] (mapv vector (range) [:a :b])))
    (is (= {:a 0 :b 1} (into {} (map vector [:a :b] (range)))))))

(deftest the-other-hofs-over-infinite-seqs
  ;; keep · map-indexed · mapcat (2 and 3 colls) · take-nth took the source whole the same way (rt-items); now a
  ;; delayed seq per step, as map / filter
  (testing "keep"
    (is (= [10 30 50] (vec (take 3 (keep (fn [x] (when (odd? x) (* 10 x))) (range))))))
    (is (= 6 (first (keep (fn [x] (when (> x 5) x)) (iterate inc 0)))))
    (is (= [false 1] (vec (take 2 (keep (fn [x] (if (= x 0) false (when (odd? x) x))) (range)))))))
  (testing "map-indexed"
    (is (= [[0 10] [1 11] [2 12]] (vec (take 3 (map-indexed vector (iterate inc 10))))))
    (is (= [0 :a] (first (map-indexed vector (cycle [:a :b])))))
    (is (= [[0 :z] [1 :a] [2 :b]] (vec (map-indexed vector (cons :z (lazy-seq [:a :b])))))))
  (testing "mapcat"
    (is (= [0 0 1 1 2] (vec (take 5 (mapcat (fn [x] [x x]) (range))))))
    (is (= [1 3 5 7] (vec (take 4 (mapcat (fn [x] (if (odd? x) [x] [])) (range))))))
    (is (= [0 :a 1 :b] (vec (take 4 (mapcat vector (range) [:a :b :c]))))))
  (testing "take-nth"
    (is (= [0 2 4] (vec (take 3 (take-nth 2 (range))))))
    (is (= [1 4 7] (vec (take 3 (take-nth 3 (iterate inc 1)))))))
  (testing "a lazy source over a finite body: the same values"
    (is (= [1 2] (vec (keep identity (lazy-seq [1 nil 2])))))
    (is (= [1 2 3] (vec (mapcat identity (lazy-seq [[1] [] [2 3]])))))
    (is (= [0 2 4] (vec (take-nth 2 (lazy-seq [0 1 2 3 4])))))
    (is (= [[0 :a] [1 :b]] (vec (map-indexed vector (lazy-seq [:a :b])))))))

(deftest zipmap-and-key-paths-take-lazy-seqs
  ;; the zipmap class: consumers that saw map/filter's eager SEQ and read no delayed seq. program-runtime.wat $zipmap
  ;; (both sides, in lock-step, ending with the shorter) and core.vs's key-path walkers / select-keys
  (testing "zipmap"
    (is (= {:a 0 :b 1} (zipmap [:a :b] (range))))
    (is (= {0 :a 1 :b} (zipmap (range) [:a :b])))
    (is (= {:a 1 :b 2} (zipmap [:a :b] (lazy-seq [1 2]))))
    (is (= {2 :a 3 :b} (zipmap (map inc (lazy-seq [1 2])) [:a :b])))
    (is (= {1 1 2 2} (zipmap (lazy-seq [1 2]) (lazy-seq [1 2 3]))))
    (is (= {:x 0 :y 1} (zipmap (cons :x (lazy-seq [:y])) (range))))
    (is (= 3 (count (zipmap (range) (lazy-seq [:a :b :c])))))
    (is (= {:a 1, :b 2, :c 3} (merge-with + {:a 1} (zipmap [:b :c] (iterate inc 2))))))
  (testing "zipmap over the other seqables, and the literal path unchanged"
    (is (= {:a 1 :b 2} (zipmap (list :a :b) [1 2])))
    (is (= {:a 1 :b 2} (zipmap [:a :b] (list 1 2 3))))
    (is (= {\a 1 \b 2} (zipmap "ab" [1 2])))          ;; a string's elements are chars (UP1 A1)
    (is (= {:a 1 :b 2} (zipmap [:a :b] [1 2 3])))
    (is (= {} (zipmap [] (range))))
    (is (= {} (zipmap nil [1])))
    (is (= 2 (:b {:a 1 :b 2}))))
  (testing "a key path / key seq that is a delayed seq"
    (is (= :deep (get-in {1 {2 {3 :deep}}} (map inc (lazy-seq [0 1 2])))))
    (is (= {1 {2 {3 :v}}} (assoc-in {} (map inc (lazy-seq [0 1 2])) :v)))
    (is (= {1 {2 {3 6}}} (update-in {1 {2 {3 5}}} (map inc (lazy-seq [0 1 2])) inc)))
    (is (= {1 {2 7}} (update-in {1 {2 5}} (map inc (lazy-seq [0 1])) + 2)))
    (is (= {1 :a 2 :b} (select-keys {1 :a 2 :b 4 :c} (map inc (lazy-seq [0 1 2])))))
    (is (= {0 :z} (select-keys {0 :z 1 :y} (take 1 (range)))))))

(deftest map-filter-stay-lazy
  (testing "(f x) runs when its element is read, and once"
    (reset! mf-calls 0)
    (let [s (map mf-counted (range))]
      (is (= 0 @mf-calls))
      (is (= 0 (first s)))
      (is (= 1 @mf-calls))
      (is (= [0 10 20] (vec (take 3 s))))
      (is (= 3 @mf-calls))
      (is (= 0 (first s)))
      (is (= 3 @mf-calls))))
  (testing "filter's predicate, likewise"
    (reset! mf-calls 0)
    (let [s (filter (fn [x] (swap! mf-calls inc) (odd? x)) (range))]
      (is (= 0 @mf-calls))
      (is (= [1 3] (vec (take 2 s))))
      (is (= 4 @mf-calls)))))

(deftest finite-results-unchanged
  (is (= [2 3 4] (map inc [1 2 3])))
  (is (= "(2 3 4)" (pr-str (map inc [1 2 3]))))
  (is (= [1 3 5] (filter odd? [1 2 3 4 5])))
  (is (= [2 4] (remove odd? (list 1 2 3 4))))
  (is (= [11 22] (map + [1 2 3] [10 20])))
  (is (= [4 6] (mapv + [1 2] [3 4])))
  (is (= 10000 (count (map inc (range 10000)))))
  (is (= [2 4] (vec (filter even? (range 1 5)))))
  (testing "a lazy-seq over a finite body: the same values, read lazily"
    (is (= [2 3 4] (map inc (lazy-seq [1 2 3]))))
    (is (= 3 (count (map inc (lazy-seq [1 2 3])))))
    (is (= [1 3] (filter odd? (lazy-seq [1 2 3]))))
    (is (nil? (seq (map inc (lazy-seq nil)))))
    (is (nil? (seq (filter odd? (lazy-seq [2 4])))))
    (is (= [4 6] (mapv + (lazy-seq [1 2]) [3 4])))
    (is (= [[0 :a] [1 :b]] (map vector (lazy-seq [0 1 2]) [:a :b])))
    (is (= 6 (reduce + (map inc (lazy-seq [0 1 2])))))
    (is (= "(1 2 3)" (pr-str (map inc (lazy-seq [0 1 2])))))))

(ns read-door-test
  "THE READ, ONE DOOR (program_runtime.vs, 2026-12-25; docs/receipts/2026-12-25-read-gaps): a record's field, a map's
   keyword and integer, a vector's element and a multimethod's method, each read through a compiled site whose thread
   remembers where the last read found it — a field's place by record type, a keyword's hash, a method table by name. A
   wrong answer here is a remembered place used for something else, so each test reads one thing until it is remembered
   and then changes what the memory rests on. Expectations are JVM Clojure's."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- g [m k] (get m k))
(defn- g3 [m k d] (get m k d))
(defn- ka [m] (:a m))
(defn- kb [m] (:b m))
(defn- n2 [v i] (nth v i))
(defn- threw? [f] (try (do (f) false) (catch :default _ true)))
(defn- sum-long [m n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (get m i))) acc)))
(defn- sum-nth [v n] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (nth v i))) acc)))

;; ── the field memo ──
(defrecord P2 [a b])
(defrecord Q2 [b a])
(defrecord Many [a b c d e f g h i j k l])

(deftest a-field-is-found-by-type-and-name
  (let [p (->P2 :pa :pb) q (->Q2 :qb :qa)]
    (dotimes [_ 3]
      (is (= [:pa :qa :pb :qb] [(ka p) (ka q) (kb p) (kb q)]) "one site, two types, the fields swapped")))
  (let [m (->Many 1 2 3 4 5 6 7 8 9 10 11 12) ks [:a :b :c :d :e :f :g :h :i :j :k :l]]
    (dotimes [_ 3] (is (= (range 1 13) (map (fn [k] (g m k)) ks))))))

(deftest a-field-is-read-now
  (let [p (->P2 [1] {:x 1})]
    (is (= [1] (ka p)))
    (is (= [2] (ka (assoc p :a [2]))))
    (is (= [1] (ka p)))
    (is (nil? (ka (assoc p :a nil))))
    (is (nil? (g3 (assoc p :a nil) :a :no)) "a nil field is found")
    (is (= false (ka (assoc p :a false))))
    (is (= :no (g3 p :zz :no)))
    (is (= 9 (g (assoc p :zz 9) :zz)) "a key past the fields")
    (is (nil? (ka (dissoc p :a))) "a record without the field is a map")
    (is (= {:x 1} (kb (dissoc p :a))))))

;; ── the keyword's hash ──
(deftest one-keyword-over-maps-of-many-shapes
  (let [ms (mapv (fn [n] (assoc (into {} (map (fn [i] [(keyword (str "k" n "_" i)) i]) (range n))) :a n)) (range 0 60))]
    (dotimes [_ 3]
      (is (= (range 0 60) (map ka ms)))
      (is (every? nil? (map ka (map (fn [m] (dissoc m :a)) ms)))))
    (is (= (range 0 60) (map (fn [i m] (ka (if (odd? i) m (assoc m :zq 1)))) (range) ms)))))

(deftest keywords-that-share-a-place-in-the-table
  ;; 1,000 keywords over 128 entries: every entry is taken over many times
  (let [ks (mapv (fn [i] (keyword (str "w" i))) (range 1000)) m (zipmap ks (range))]
    (dotimes [_ 2] (is (every? true? (map (fn [k i] (= i (g m k))) ks (range)))))
    (is (every? nil? (map (fn [k] (g {:other 1} k)) ks)))))

(deftest keywords-by-length
  ;; the entry holds 80 bytes of text, and 16 is the last length read in the door itself
  (doseq [n [1 6 7 8 14 15 16 17 40 78 79 80 81 200]]
    (let [t (apply str (repeat n "q")) k (keyword t) o (keyword (str (subs t 1) "r")) m {k n}]
      (dotimes [_ 3]
        (is (= [n nil n] [(g m k) (g m o) (g m (keyword t))]) (str "length " n)))
      (is (= :no (g3 m o :no))))))

;; ── the raw integer key and index ──
(deftest a-loop-counter-as-key-and-index
  (let [n 5000 v (vec (range n)) m (zipmap (range n) (range n)) want (quot (* n (dec n)) 2)]
    (is (= want (sum-long m n)))
    (is (= want (sum-nth v n)))
    (is (threw? (fn [] (sum-nth v (inc n)))))
    (is (= 6 (loop [i 0 acc 0] (if (< i 4) (recur (inc i) (+ acc (get {1 1 2 2 3 3} i 0))) acc))))))

(deftest a-key-past-32-bits
  (let [m {4294967297 :big 1 :one -1 :minus}]
    (is (= [nil :one :big :minus]
           [(loop [i 4294967296 r nil] (if (< i 4294967297) (recur (inc i) (get m i)) r))
            (loop [i 1 r nil] (if (< i 2) (recur (inc i) (get m i)) r))
            (loop [i 4294967297 r nil] (if (< i 4294967298) (recur (inc i) (get m i)) r))
            (loop [i -1 r nil] (if (< i 0) (recur (inc i) (get m i)) r))]))
    (is (threw? (fn [] (loop [i 4294967296 r nil] (if (< i 4294967297) (recur (inc i) (nth [1 2] i)) r)))))
    (is (threw? (fn [] (loop [i -1 r nil] (if (< i 0) (recur (inc i) (nth [1 2] i)) r)))))))

(deftest a-counter-over-what-is-no-map-or-vector
  (is (= [nil nil 1 :b \b]
         [(loop [i 0 r 1] (if (< i 1) (recur (inc i) (get nil i)) r))
          (loop [i 0 r 1] (if (< i 1) (recur (inc i) (get (list 1 2) i)) r))
          (loop [i 0 r nil] (if (< i 2) (recur (inc i) (get #{0 1} i)) r))
          (loop [i 0 r nil] (if (< i 2) (recur (inc i) (get [:a :b] i)) r))
          (loop [i 0 r nil] (if (< i 2) (recur (inc i) (nth "ab" i)) r))]))
  (is (= [2 :c] [(loop [i 0 r nil] (if (< i 2) (recur (inc i) (get (sorted-map 0 1 1 2) i)) r))
                 (loop [i 0 r nil] (if (< i 3) (recur (inc i) (nth (list :a :b :c) i)) r))])))

(deftest the-same-reads-while-reads-are-tracked
  (let [m {:a 1 :b 2 5 6} p (->P2 7 8)]
    (is (= [1 6 7] [(ka m) (g m 5) (ka p)]))
    (vs.core/rt-read-tracking! true)
    (let [r [(ka m) (g m 5) (ka p) (kb m)] marks (vs.core/rt-read-tracking! nil)]
      (is (= [1 6 7 2] r))
      (is (some (fn [i] (not= 0 (.charCodeAt marks i))) (range 0 (count marks))) "a remembered read is still noted"))
    (is (= [1 2 6 7] [(ka m) (kb m) (g m 5) (ka p)]))))

;; ── the multimethod by its name ──
(defmulti rd-m (fn [x] (:kind x)))
(defmethod rd-m :a [_] 1)
(defmethod rd-m :b [_] 2)
(defmulti rd-k :kind)
(defmethod rd-k :a [_] :ka)
(defmethod rd-k :default [x] [:default (:kind x)])
(defn- call-m [x] (rd-m x))
(defn- call-k [x] (rd-k x))
(defrecord K1 [kind])
(def rd-f (fn [x] [:f x]))
(def rd-key :kind)
(def rd-map {:x 1})
(def ^:dynamic *rd-d* (fn [x] [:root x]))
(defn- call-f [x] (rd-f x))
(defn- call-key [x] (rd-key x))
(defn- call-map [x] (rd-map x))
(defn- call-d [x] (*rd-d* x))

(deftest a-method-changed-after-it-is-remembered
  (dotimes [_ 3] (is (= [1 2] [(call-m {:kind :a}) (call-m {:kind :b})])))
  (is (= 1 (call-m (->K1 :a))) "a record's kind")
  (defmethod rd-m :a [_] 10)
  (is (= 10 (call-m {:kind :a})))
  (is (= 2 (call-m {:kind :b})))
  (remove-method rd-m :b)
  (is (threw? (fn [] (call-m {:kind :b}))))
  (defmethod rd-m :b [_] 2)
  (defmethod rd-m :a [_] 1)
  (is (= [1 2] [(call-m {:kind :a}) (call-m {:kind :b})]))
  (is (threw? (fn [] (call-m {:kind :zz}))))
  (is (threw? (fn [] (call-m nil)))))

(deftest a-keyword-dispatch-and-its-default
  (dotimes [_ 3]
    (is (= [:ka [:default :q] [:default nil] :ka]
           [(call-k {:kind :a}) (call-k {:kind :q}) (call-k {}) (call-k (->K1 :a))]))))

(deftest the-name-given-another-value
  (dotimes [_ 2] (is (= 1 (call-m {:kind :a}))))
  (is (= :other (with-redefs [rd-m (fn [_] :other)] (call-m {:kind :a}))))
  (is (= 1 (call-m {:kind :a})))
  (is (= :ka (with-redefs [rd-m rd-k] (call-m {:kind :a}))) "another multimethod under the name")
  (is (= 1 (call-m {:kind :a}))))

(deftest a-name-that-holds-any-callable
  (dotimes [_ 2]
    (is (= [:f 1] (call-f 1)))
    (is (= 5 (call-key {:kind 5})))
    (is (= [1 nil] [(call-map :x) (call-map :y)]))
    (is (= [:root 1] (call-d 1)))
    (is (= [:bound 1] (binding [*rd-d* (fn [x] [:bound x])] (call-d 1))))
    (is (= [:root 1] (call-d 1))))
  (is (= [:g 1] (with-redefs [rd-f (fn [x] [:g x])] (call-f 1))))
  (is (threw? (fn [] (with-redefs [rd-f 7] (call-f 1))))))

;; ── the call's argument: an expression that calls nothing goes with the name, any other keeps its order ──
(defn- pick-m [n a b] (loop [i 0 acc 0] (if (< i n) (recur (inc i) (+ acc (rd-m (if (even? i) a b)))) acc)))
(defn- arith-f [n] (loop [i 0 r []] (if (< i n) (recur (inc i) (conj r (rd-f (+ i 1)))) r)))
(def rd-order (fn [x] [:old x]))
(defn- redefines [] (alter-var-root #'rd-order (fn [_] (fn [x] [:new x]))) 7)
(defn- call-order [] (rd-order (redefines)))

(deftest the-argument-of-a-call-by-name
  (is (= 3000 (pick-m 2000 {:kind :a} {:kind :b})))
  (is (= 2000 (pick-m 2000 {:kind :a} (->K1 :a))))
  (is (= [[:f 1] [:f 2] [:f 3]] (arith-f 3)))
  (is (= [:old 7] (call-order)) "the function is read before its argument runs")
  (is (= [:new 7] (call-order))))

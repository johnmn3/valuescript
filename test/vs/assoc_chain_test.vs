(ns assoc-chain-test
  "THE ASSOC CHAIN (John, 2026-12-23: in-place writes only where the compiler can prove a single-owner assoc chain;
   analyzer.vs ac-*, core.vs prog-h-ac-open / -step / -last). Two or more assocs whose answers between have no name are
   written over one transient. Every row holds what the calls answer as written; the last holds the saving itself."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- mk [n] (loop [i 0 m {}] (if (< i n) (recur (inc i) (assoc m (keyword (str "k" i)) i)) m)))
;; the same writes one at a time: each answer has a name, so no chain
(defn- one-by-one [m & kvs] (loop [m m kvs kvs] (if (seq kvs) (let [m2 (assoc m (first kvs) (second kvs))] (recur m2 (nnext kvs))) m)))

(deftest a-chain-answers-what-its-assocs-do
  (doseq [n [0 1 2 7 8 9 16 33 400]]
    (let [m (mk n) before (pr-str m)
          want2 (one-by-one m :k0 :a :z :b)
          want4 (one-by-one m :k0 :a :z :b :k1 :c :y :d)]
      (testing (str n " entries")
        (is (= want2 (assoc (assoc m :k0 :a) :z :b)))
        (is (= want2 (-> m (assoc :k0 :a) (assoc :z :b))))
        (is (= want2 (assoc m :k0 :a :z :b)))
        (is (= want4 (assoc (assoc m :k0 :a :z :b) :k1 :c :y :d)))
        (is (= want4 (assoc m :k0 :a :z :b :k1 :c :y :d)))
        (is (= (pr-str want4) (pr-str (assoc m :k0 :a :z :b :k1 :c :y :d))) "the same order")
        (is (= (hash want2) (hash (assoc m :k0 :a :z :b))))
        (is (= before (pr-str m)) "the map written from is unchanged"))))
  (is (= {:a 2} (assoc (assoc {} :a 1) :a 2)) "the last write of a key wins")
  (is (= {:a 1 nil 2 [1 2] 3} (assoc (assoc (assoc {} :a 1) nil 2) [1 2] 3)))
  (is (= {:a nil :b false} (assoc (assoc {} :a nil) :b false)) "nil and false are values")
  (is (= {:a nil} (assoc (assoc {:a nil} :a nil) :a nil))))

(deftest nothing-changed-is-the-same-map
  (let [m {:a 1 :b "x"} b (:b m)]
    (is (identical? m (assoc (assoc m :a 1) :b b)))
    (is (identical? m (assoc m :a 1 :b b)))
    (is (not (identical? m (assoc m :a 1 :b "y"))))))

(deftest metadata-is-kept
  (let [m (with-meta {:a 1} {:doc "d"})]
    (is (= {:doc "d"} (meta (assoc (assoc m :b 2) :c 3))))
    (is (= {:doc "d"} (meta (assoc m :b 2 :c 3))))
    (is (= {:a 1 :b 2 :c 3} (assoc m :b 2 :c 3)))
    (is (nil? (meta (assoc {:a 1} :b 2 :c 3))))))

(defrecord Pt [x y])

(deftest every-other-target-answers-as-it-did
  (is (= {:a 1 :b 2} (assoc (assoc nil :a 1) :b 2)))
  (is (= {:a 1 :b 2 :c 3} (assoc nil :a 1 :b 2 :c 3)))
  (is (= [9 8 3 7] (assoc (assoc (assoc [1 2 3] 0 9) 1 8) 3 7)) "a vector, with an append")
  (is (= [9 8 3] (assoc [1 2 3] 0 9 1 8)))
  (let [p (assoc (assoc (->Pt 1 2) :x 5) :y 6)]
    (is (instance? Pt p))
    (is (= (->Pt 5 6) p)))
  (let [p (assoc (->Pt 1 2) :x 5 :z 6)]
    (is (instance? Pt p))
    (is (= 6 (:z p))))
  (let [s (assoc (assoc (sorted-map :m 0) :z 1) :a 2)]
    (is (sorted? s))
    (is (= [[:a 2] [:m 0] [:z 1]] (vec s))))
  (is (thrown? ClassCastException (assoc (assoc #{1} :a 1) :b 2)))
  (is (thrown? IndexOutOfBoundsException (assoc (assoc [1] 0 2) 5 3)))
  (is (thrown? Throwable (assoc (assoc (transient {}) :a 1) :b 2)) "a transient the program made is not assoc's"))

(deftest operands-run-once-and-in-order
  (let [log (atom []) say (fn [x] (swap! log conj x) x)]
    (is (= {:a 1 :b 2 :c 3} (assoc (assoc (assoc (say {}) (say :a) (say 1)) (say :b) (say 2)) (say :c) (say 3))))
    (is (= [{} :a 1 :b 2 :c 3] @log))
    (reset! log [])
    (is (= {:a 1 :b 2} (assoc (say {}) (say :a) (say 1) (say :b) (say 2))))
    (is (= [{} :a 1 :b 2] @log))
    (reset! log [])
    (is (= {:a 1 :b 2 :c 3} (assoc (assoc (say {}) (say :a) (say 1)) (say :b) (say 2) (say :c) (say 3))))
    (is (= [{} :a 1 :b 2 :c 3] @log))
    (reset! log [])
    (is (thrown? Throwable (assoc #{} (say :a) 1 (say :b) 2)))
    (is (= [:a :b] @log) "every operand runs before the first write")))

(deftest a-throw-mid-chain-leaves-the-map-alone
  (let [m (mk 40) before (pr-str m)]
    (dotimes [_ 50]
      (is (= :thrown (try (assoc (assoc (assoc m :k1 :x) :new 1) :y (throw (ex-info "stop" {})))
                          (catch Exception _ :thrown)))))
    (is (= before (pr-str m)))
    (is (= 41 (count (assoc (assoc m :k1 :x) :new 1))))))

(deftest an-operand-may-read-and-chain-over-the-same-map
  (let [m (mk 12)]
    (is (= (one-by-one m :a 12 :b (one-by-one m :c 1 :d 2))
           (assoc (assoc m :a (count m)) :b (assoc (assoc m :c 1) :d 2))))
    (is (= 12 (count m))))
  (let [f (fn f [m n] (if (= n 0) m (f (assoc (assoc m n n) (- n) (count m)) (dec n))))
        r (f {} 200)]
    (is (= 400 (count r)))
    (is (= 0 (get r -200)))
    (is (= 398 (get r -1)))))

(defn- swaps [a n] (dotimes [i n] (swap! a (fn [m] (assoc (assoc m :i i) :j (inc (or (:j m) 0)))))))

(deftest a-stored-answer-outlives-its-frame
  (let [a (atom {}) kept (atom [])]
    (dotimes [i 300]
      (swap! a (fn [m] (assoc (assoc m (keyword (str "s" (mod i 40))) i) :last i)))
      (when (= 0 (mod i 50)) (swap! kept conj @a)))
    (is (= 41 (count @a)))
    (is (= 299 (:last @a)))
    (is (= [0 50 100 150 200 250] (mapv :last @kept)))
    (is (= [2 41 41 41 41 41] (mapv count @kept))))
  (let [a (atom {})]
    (dorun (map deref (mapv (fn [_] (future (swaps a 200))) (range 3))))
    (is (= 600 (:j @a)) "a lost swap retries over the map it reads")))

(let [assoc (fn [m k v] [:mine m k v])]
  (deftest a-local-named-assoc-is-called-as-written
    (is (= [:mine [:mine {} :a 1] :b 2] (assoc (assoc {} :a 1) :b 2)))))

(defn- allocs [] (let [s (vs.core/rt-kstat-alloc) v (vs.core/rt-kstat-at s 11)] (vs.core/rt-kstat-free s) v))
(defn- per [f m n] (let [a (allocs)] (loop [i 0 s 0] (if (< i n) (recur (inc i) (+ s (count (f m i)))) s)) (/ (double (- (allocs) a)) n)))
(defn- chained [m i] (assoc (assoc (assoc m :k0 i) :k1 i) :z i))
(defn- named [m i] (let [a (assoc m :k0 i) b (assoc a :k1 i) c (assoc b :z i)] (if (identical? a b) nil c)))

(deftest one-map-is-made-not-one-a-write
  (let [m (mk 8)]
    (is (= (chained m 5) (named m 5)))
    (is (< (per chained m 2000) (* 0.75 (per named m 2000))) "fewer blocks than the same writes, each named")))

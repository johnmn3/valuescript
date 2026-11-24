;; native_reduce_test.vs — c-speed U2.1 NR: NATIVE REDUCE per representation (core.vs prog--reduce--3 / --2,
;; prog--reduce-kv; the brief docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md §2.2). (reduce f init SRC) asks
;; SRC's representation once and runs its own loop, reducing exactly the elements, in exactly the order, that (seq SRC)
;; yields: a vector by index, a map by its key and value vectors (one MapEntry a step for a 2-arg f; reduce-kv takes the
;; 3-arg step and makes none), a list, a string by its CHARACTERS, a range, a sorted collection in order, a LineRange by
;; its lines, a generator a step at a time. Every expectation is JVM Clojure's. Proven form by form in THE SESSION over the
;; dev image 5402ddae60e45ed8 before the probe pair (u2/u2.1/core.md, .work/core-lane/sp11 and sp14).
(ns native-reduce-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defn- same-as-seq? [f init src] (= (reduce f init src) (reduce f init (seq src))))

(deftest each-source-reduces-as-its-seq
  (testing "a vector"
    (is (= 6 (reduce + 0 [1 2 3])))
    (is (same-as-seq? conj [] [1 2 3])))
  (testing "a map: its entries in seq order, each a MapEntry"
    (is (= [[:a 1] [:b 2]] (reduce conj [] {:a 1 :b 2})))
    (is (same-as-seq? conj [] {:a 1 :b 2}))
    (is (= [true true] (reduce (fn [a e] (conj a (map-entry? e))) [] {:a 1 :b 2})))
    (let [big (zipmap (range 100) (range 100 200))]
      (is (same-as-seq? conj [] big)))
    (is (= 0 (reduce + {})))
    (is (= 7 (reduce + 7 {}))))
  (testing "a list"
    (is (= [1 2 3] (reduce conj [] '(1 2 3))))
    (is (same-as-seq? conj [] '(1 2 3))))
  (testing "a string, by characters as (seq s) yields them"
    (is (= [97 233 8364 55357 56832] (mapv int (reduce conj [] "aé€😀"))))   ;; UTF-16 units, as Clojure (B1)
    (is (= (vec (seq "aé€😀")) (reduce conj [] "aé€😀")))
    (is (= "ab" (reduce str "ab"))))
  (testing "a range"
    (is (= 45 (reduce + 0 (range 10))))
    (is (= 45 (reduce + (range 10))))
    (is (= 18 (reduce + 0 (range 0 10 3))))
    (is (= 30 (reduce + 0 (range 10 0 -2))))
    (is (same-as-seq? conj [] (range 5)))
    (is (= 10 (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) 0 (range)))))
  (testing "a sorted collection, in order"
    (is (= [1 2 3] (reduce conj [] (sorted-set 3 1 2))))
    (is (= [[1 :a] [3 :c]] (reduce conj [] (sorted-map 3 :c 1 :a))))
    (is (same-as-seq? conj [] (sorted-map 3 :c 1 :a))))
  (testing "a set"
    (is (same-as-seq? conj [] #{1 2 3})))
  (testing "generators, read a step at a time"
    (is (= 10 (reduce + 0 (take 5 (iterate inc 0)))))
    (is (= [:x :x :x] (reduce conj [] (take 3 (repeat :x)))))
    (is (= [1 2 1 2 1] (reduce conj [] (take 5 (cycle [1 2])))))
    (is (= [7 7] (reduce conj [] (take 2 (repeatedly (fn [] 7))))))
    (is (= 10 (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) 0 (iterate inc 0))))
    (is (= [:y :y :y] (reduce (fn [a x] (if (> (count a) 2) (reduced a) (conj a x))) [] (repeat :y))))))

(deftest reduce-kv-takes-the-three-arg-step
  (is (= [[:a 1] [:b 2]] (reduce-kv (fn [a k v] (conj a [k v])) [] {:a 1 :b 2})))
  (is (= [[0 :x] [1 :y]] (reduce-kv (fn [a i x] (conj a [i x])) [] [:x :y])))
  (is (= 0 (reduce-kv (fn [a k v] (conj a k)) 0 nil)))
  (is (= [:a] (reduce-kv (fn [a k v] (if (= k :b) (reduced a) (conj a k))) [] (sorted-map :a 1 :b 2 :c 3))))
  (is (= :stop (reduce-kv (fn [a i x] (if (= i 1) (reduced :stop) a)) 0 [5 6 7])))
  (is (= [[1 :a] [2 :b]] (reduce-kv (fn [a k v] (conj a [k v])) [] (sorted-map 2 :b 1 :a))))
  (let [big (zipmap (range 100) (range 100 200))]
    (is (= (reduce-kv (fn [a k v] (conj a [k v])) [] big) (reduce (fn [a e] (conj a [(key e) (val e)])) [] (seq big))))))

(defrecord NrRec [a b])
(deftest a-record-reduces-by-its-fields
  (is (= [[:a 1] [:b 2]] (reduce-kv (fn [acc k v] (conj acc [k v])) [] (->NrRec 1 2)))))

(deftest reduce-kv-makes-no-map-entry
  ;; a 1,000-entry map: reduce-kv's step allocates nothing a step (the key and value vectors are the walk's two blocks);
  ;; reduce's 2-arg step gets a MapEntry minted a step. MEASURED before (U2.0-RESULT §3 Table C): map-reduce-kv allocated
  ;; 13,082 B an entry, map-reduce-entries 10,773
  (let [mm (zipmap (range 1000) (range 1000))
        _ (m/lap!)
        a (reduce-kv (fn [acc k v] acc) 0 mm)
        [kv-alloc _] (m/lap-bytes (m/lap!))
        b (reduce (fn [acc e] acc) 0 mm)
        [e-alloc _] (m/lap-bytes (m/lap!))]
    (is (= 0 a))
    (is (= 0 b))
    ;; MEASURED (the relink's pair 08ea20e5, u2/u2.1/probe/nr_class3.vs): a MapEntry is a two-slot kernel vector, 1,155 B
    ;; (rt-map-entry = (vector k v)); reduce-kv 1,340 B an entry, all of it the key and value vectors (rt-map-keys 998 B a
    ;; key, rt-map-vals 313: 64-B slots, a span minted a key); reduce over the entries 2,502 = reduce-kv's walk + one
    ;; MapEntry a step. The row reads that design: reduce-kv mints no MapEntry (at least a MapEntry less an entry than the
    ;; entries walk), and the entries walk mints one a step and nothing more (pitems' copied entry vector measured 11,240 B
    ;; an entry on the first pair 585c332b). The lane's first bars (64 B and 1,024 B an entry) assumed the two vectors
    ;; cost nothing; the done bar's < 1,024 B an entry for both rows (U2.1-CHANGES §3) is U2.1-RESULT's gap
    (is (< kv-alloc (- e-alloc (* 1000 1000))))
    (is (< e-alloc (+ kv-alloc (* 1400 1000))))))

(defn- a4-count [build]
  ;; how many times the counted fn ran by the end of (build g) — pkt_a4_lazy_test.vs's instrument
  (let [a (atom 0)
        g (fn [x] (swap! a inc) x)]
    (build g)
    @a))

(deftest realisation-counts
  (testing "construction and first-chunk reads stay pkt_a4_lazy_test.vs's (the installed pair answers each, 2026-11-07)"
    (is (= 1 (a4-count (fn [g] (sequence (map g) (range 5))))))
    (is (= 32 (a4-count (fn [g] (first (sequence (map g) (range 100)))))))
    (is (= 32 (a4-count (fn [g] (doall (take 3 (sequence (map g) (range 100))))))))
    (is (= 32 (a4-count (fn [g] (first (sequence (map g) (range))))))))
  (testing "a reduce or transduce over an unchunked source reads only as far as it goes"
    (is (= 3 (a4-count (fn [g] (transduce (take 3) conj [] (map g (iterate inc 0)))))))
    (is (= 3 (a4-count (fn [g] (reduce (fn [a x] (if (= x 2) (reduced a) a)) 0 (map g (iterate inc 0)))))))
    (is (= 5 (a4-count (fn [g] (into [] (map g) (range 5))))))))

;; c-speed U2.1 NR, lane CORE-3 (u2/u2.1/core3.md): a finite Long range, (range), iterate and a cycle over a delayed coll
;; are GENERATOR carriers (core.vs lazy-seq-gen: their state in raw slots 4-7), and reduce runs the generator's own loop
;; — the numbers by arithmetic, iterate's f from its seed, the cycled seq again and again — never their seq, as Clojure's
;; LongRange / Iterate / Cycle reduce (IReduce). Their seq, class and realisation are the thunk's, unchanged
(deftest a-range-reduces-by-arithmetic
  (testing "the numbers of its seq, in its order"
    (is (= [0 1 2 3 4] (reduce conj [] (range 5))))
    (is (= 45 (reduce + (range 10))))
    (is (= 18 (reduce + 0 (range 0 10 3))))
    (is (= 30 (reduce + 0 (range 10 0 -2))))
    (is (= [-3 -2 -1 0 1 2] (reduce conj [] (range -3 3))))
    (is (= 0 (reduce + (range 0))))
    (is (= 7 (reduce + 7 (range 0))))
    (is (= 0 (reduce + (range 1))))
    (is (same-as-seq? conj [] (range 100 -100 -7))))
  (testing "at the i32 edge, and past it (a named carrier, walked as before)"
    (is (= 15032385501 (reduce + 0 (range 2147483640 2147483647))))
    (is (= 21474836445 (reduce + 0 (range 2147483640 2147483650)))))
  (testing "a held range, realised first, reduces to the same answer"
    (let [r (range 50)]
      (is (= 50 (count (seq r))))
      (is (= 1225 (reduce + 0 r)))
      (is (= (reduce conj [] r) (reduce conj [] (seq r))))))
  (testing "a reduced answer ends the walk"
    (is (= 10 (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) 0 (range 100))))
    (is (= 1 (reduce (fn [a x] (if (= x 2) (reduced a) (+ a x))) (range 10)))))
  (testing "a range past 2^20 numbers (read lazily, a chunk at a time), at its head and past its first chunk"
    (is (= 12 (reduce (fn [a x] (if (> x 6) (reduced a) (+ a x))) 0 (range 0 3000000 2))))
    (is (= 6 (reduce (fn [a x] (if (> x 3) (reduced a) (+ a x))) (range 2000000))))
    (is (= 99 (reduce (fn [a x] (if (> x 34) (reduced a) (+ a x))) 0 (nthrest (range 2000000) 32)))))
  (testing "the range's builder is never made: the arithmetic allocates under half of the walk over its realised seq"
    (let [f (fn [a x] a)
          _ (m/lap!)
          a (reduce f 0 (range 100000))
          [arith _] (m/lap-bytes (m/lap!))
          b (reduce f 0 (seq (range 100000)))
          [walk _] (m/lap-bytes (m/lap!))]
      (is (= 0 a))
      (is (= 0 b))
      (is (< arith (quot walk 2))))))

(deftest generators-reduce-as-unfolds
  (testing "(range): a count from its start"
    (is (= 10 (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) 0 (range))))
    (is (= 10 (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) (range))))
    (is (= 10 (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) 0 (rest (range))))))
  (testing "iterate: f runs for the elements the reduce takes, as Clojure's Iterate.reduce; the seq keeps its own cache"
    (let [n (atom 0)
          it (iterate (fn [x] (swap! n inc) (inc x)) 0)]
      (is (= 3 (reduce (fn [a x] (if (= x 3) (reduced a) (+ a x))) 0 it)))
      (is (= 3 @n))
      (is (= 0 (first it)))
      (is (= '(0 1 2) (take 3 it)))
      (is (= 5 @n)))
    (is (= 10 (reduce (fn [a x] (if (> x 4) (reduced a) (+ a x))) (iterate inc 0))))
    (is (= [7 8] (reduce (fn [a x] (reduced [a x])) (iterate inc 7)))))
  (testing "cycle: its coll again and again, the coll realised once"
    (is (= [2 3 2 3 2] (reduce (fn [a x] (if (> (count a) 4) (reduced a) (conj a x))) [] (cycle (map inc [1 2])))))
    (is (= 7 (reduce (fn [a x] (if (> a 6) (reduced a) (+ a x))) (cycle (map inc [1 2])))))
    (is (= [1 2 3 1 2] (reduce (fn [a x] (if (> (count a) 4) (reduced a) (conj a x))) [] (cycle [1 2 3]))))
    (let [n (atom 0)
          c (cycle (map (fn [x] (swap! n inc) x) (list 1 2 3)))]
      (is (= [1 2 3 1 2 3 1 2] (reduce (fn [a x] (if (> (count a) 7) (reduced a) (conj a x))) [] c)))
      (is (= 3 @n))))
  (testing "repeat: one value read off its one cell"
    (is (= [:y :y :y] (reduce (fn [a x] (if (> (count a) 2) (reduced a) (conj a x))) [] (repeat :y)))))
  (testing "repeatedly is a lazy seq, as Clojure's is: a reduce of a held one walks its cache (brief §2.4)"
    (let [n (atom 0)
          s (repeatedly (fn [] (swap! n inc)))]
      (is (= [1 2 3] (reduce (fn [a x] (if (> (count a) 2) (reduced a) (conj a x))) [] s)))
      (is (= 4 @n))
      (is (= '(1 2 3) (take 3 s)))
      (is (= 4 @n))))
  (testing "transduce and into over a generator"
    (is (= [0 1 2] (transduce (take 3) conj [] (iterate inc 0))))
    (is (= [0 1 2] (transduce (take 3) conj [] (range))))
    (is (= [2 3 2 3] (into [] (take 4) (cycle (map inc [1 2])))))
    (is (= 6 (transduce (comp (map inc) (take 3)) + 0 (range 100))))))

(deftest generators-keep-their-seq-and-class
  (is (= "clojure.lang.LongRange" (.getName (class (range 10)))))
  (is (= "clojure.lang.Iterate" (.getName (class (range)))))
  (is (= "clojure.lang.Iterate" (.getName (class (iterate inc 0)))))
  (is (= "clojure.lang.Cycle" (.getName (class (cycle (map inc [1]))))))
  (is (chunked-seq? (range 10)))
  (is (= '(0 1 2) (seq (range 3))))
  (is (= 100 (count (range 100))))
  (is (= '(5 6) (take 2 (iterate inc 5))))
  (is (= '(2 3 2 3) (take 4 (cycle (map inc [1 2])))))
  (is (= '(0 1 2) (take 3 (range 2000000)))))

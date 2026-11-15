(ns pkt-a4-lazy-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packet A4 — fully lazy seqs, Clojure's model (2026-10-04: "Fully lazy seqs, exactly how
;; Clojure works"). core.vs, the LAZY SEQS block: every seq fn answers a delayed seq; nothing of its source is read
;; and no fn of the caller's runs until an element is asked for; a chunked source (a vector, a finite range, map /
;; filter / keep … over one) is realized 32 items at a time, an unchunked one (a list, a lazy-seq, (range),
;; iterate …) one item a step. Every count below is JVM Clojure 1.12's (the corpus pins most of them).
;;
;; Before (MEASURED on the committed builder at c9f0a0d2): `(map f [1 2 3])` ran f three times at construction;
;; `(first (map f (vec (range 100))))` ran it 100 times; concat, take, drop, partition, interpose, distinct, dedupe,
;; sequence over a finite source all read it whole at construction, and over an infinite one
;; (`(take 3 (sequence (map inc) (range)))`, `(take 3 (concat (range) [1]))`, `(take 3 (cycle (range)))`) never
;; returned — they realized the source until the slab's end and trapped.

(defn a4-count [build]
  ;; how many times the counted fn ran by the end of (build g)
  (let [a (atom 0)
        g (fn [x] (swap! a inc) x)]
    (build g)
    @a))

(deftest nothing-runs-at-construction
  (testing "the seq fns over a FINITE source run nothing until read"
    (is (= 0 (a4-count (fn [g] (map g [1 2 3])))))
    (is (= 0 (a4-count (fn [g] (map g (range 5))))))
    (is (= 0 (a4-count (fn [g] (filter g [1 2 3])))))
    (is (= 0 (a4-count (fn [g] (remove g [1 2 3])))))
    (is (= 0 (a4-count (fn [g] (keep g [1 2 3])))))
    (is (= 0 (a4-count (fn [g] (map-indexed (fn [i x] (g x)) [1 2 3])))))
    (is (= 0 (a4-count (fn [g] (keep-indexed (fn [i x] (g x)) [1 2 3])))))
    (is (= 0 (a4-count (fn [g] (take 3 (map g (range 100)))))))
    (is (= 0 (a4-count (fn [g] (drop 2 (map g (range 100)))))))
    (is (= 0 (a4-count (fn [g] (take-while g [1 2 3])))))
    (is (= 0 (a4-count (fn [g] (drop-while g [1 2 3])))))
    (is (= 0 (a4-count (fn [g] (take-nth 2 (map g (range 5)))))))
    (is (= 0 (a4-count (fn [g] (concat (map g [1 2]) (map g [3 4]))))))
    (is (= 0 (a4-count (fn [g] (distinct (map g (range 5)))))))
    (is (= 0 (a4-count (fn [g] (dedupe (map g (range 5)))))))
    (is (= 0 (a4-count (fn [g] (interpose 0 (map g (range 5)))))))
    (is (= 0 (a4-count (fn [g] (partition 2 (map g (range 6)))))))
    (is (= 0 (a4-count (fn [g] (partition-all 2 (map g (range 5)))))))
    (is (= 0 (a4-count (fn [g] (map + (map g [1 2]) [3 4])))))
    (is (= 0 (a4-count (fn [g] (repeatedly 3 (fn [] (g 1))))))))
  (testing "Clojure's own construction-time reads"
    ;; mapcat is (apply concat (map f coll)): apply realizes four elements (a chunked source: its first chunk)
    (is (= 4 (a4-count (fn [g] (mapcat (fn [x] (g x) [x]) (list 1 2 3 4 5 6 7 8 9 10))))))
    (is (= 5 (a4-count (fn [g] (mapcat (fn [x] (g x) [x]) (range 5))))))
    ;; sequence buffers one output at construction
    (is (= 1 (a4-count (fn [g] (sequence (map g) (range 5))))))))

(deftest realization-granularity
  (testing "a chunked source realizes a whole 32-block"
    (is (= 32 (a4-count (fn [g] (first (map g (vec (range 100))))))))
    (is (= 32 (a4-count (fn [g] (nth (map g (vec (range 100))) 0)))))
    (is (= 32 (a4-count (fn [g] (first (map g (range 1 50)))))))
    (is (= 49 (a4-count (fn [g] (nth (map g (range 1 50)) 32)))))
    (is (= 32 (a4-count (fn [g] (first (filter (fn [x] (g x) (even? x)) (range 1 50)))))))
    (is (= 32 (a4-count (fn [g] (first (keep g (vec (range 100))))))))
    (is (= 32 (a4-count (fn [g] (first (map-indexed (fn [i x] (g x)) (vec (range 100))))))))
    (is (= 32 (a4-count (fn [g] (first (keep-indexed (fn [i x] (g x)) (vec (range 100)))))))))
  (testing "a chunked result stays chunked: chained maps each batch by 32"
    (let [fc (atom 0)
          gc (atom 0)
          s (map (fn [x] (swap! gc inc) x) (map (fn [x] (swap! fc inc) x) (range 1 50)))]
      (first s)
      (is (= [32 32] [@fc @gc]))))
  (testing "an unchunked source realizes one element a step"
    (is (= 1 (a4-count (fn [g] (first (map g (list 1 2 3)))))))
    (is (= 1 (a4-count (fn [g] (let [lz (fn lz [n] (lazy-seq (cons n (lz (inc n)))))] (first (map g (lz 0))))))))
    (is (= 3 (a4-count (fn [g] (dorun (take 3 (map g (iterate inc 0))))))))
    (is (= 3 (a4-count (fn [g] (nth (map g (iterate inc 0)) 2)))))
    (is (= 3 (a4-count (fn [g] (first (drop 2 (map g (iterate inc 0))))))))
    (is (= 2 (a4-count (fn [g] (next (map g (iterate inc 0)))))))
    (is (= 1 (a4-count (fn [g] (rest (map g (iterate inc 0))))))))
  (testing "take's output is unchunked even over a chunked source"
    (is (= 1 (a4-count (fn [g] (first (map g (take 40 (range 100)))))))))
  (testing "a realized element is kept: walks after the first run nothing"
    (is (= 3 (a4-count (fn [g] (let [s (map g [1 2 3])] (doall s) (dorun s) (vec s))))))
    (is (= 4 (a4-count (fn [g] (let [s (map g (iterate inc 0))] (doall (take 2 s)) (doall (take 4 s)))))))
    (is (= 4 (a4-count (fn [g] (let [s (filter (fn [x] (g x) (odd? x)) [1 2 3 4])] (dorun s) (count s))))))))

(deftest infinite-sources-end
  ;; the eager-infinite-seq crash: each of these realized its unbounded source until the slab's end and trapped
  (testing "the seq family over an infinite source answers what is read"
    (is (= [1 2 3] (vec (take 3 (map inc (map inc (iterate inc -1)))))))
    (is (= [2 4 6] (vec (take 3 (filter even? (map inc (iterate inc 1)))))))
    (is (= [0 1 2] (vec (take 3 (concat (range) [:never])))))
    (is (= [0 0 1] (vec (take 3 (mapcat (fn [x] [x x]) (range))))))
    (is (= [1 2 3] (vec (take 3 (sequence (map inc) (range))))))
    (is (= [[0 1] [2 3]] (vec (take 2 (sequence (partition-all 2) (range))))))
    (is (= [0 1 2] (vec (take 3 (cycle (range))))))
    (is (= [0 1 2] (vec (take-while (fn [x] (< x 3)) (map identity (range))))))
    (is (= [5 6] (vec (take 2 (drop-while (fn [x] (< x 5)) (map identity (range)))))))
    (is (= [[0 1] [2 3]] (vec (take 2 (partition 2 (range))))))
    (is (= [[0 1] [2 3]] (vec (take 2 (partition-all 2 (range))))))
    (is (= [0 1 2] (vec (take 3 (distinct (map (fn [x] (quot x 2)) (range)))))))
    (is (= [0 1 2] (vec (take 3 (dedupe (map (fn [x] (quot x 2)) (range)))))))
    (is (= [0 :s 1] (vec (take 3 (interpose :s (range))))))
    (is (= [[0 :a] [1 :b]] (vec (map vector (range) [:a :b]))))
    (is (= [0 3 6] (vec (take 3 (take-nth 3 (range))))))
    (is (= [7 7] (vec (take 2 (repeatedly (fn [] 7))))))
    (is (= 100 (nth (map inc (range)) 99)))))

(deftest values-and-shapes
  (testing "the values are Clojure's"
    (is (= [2 3 4] (vec (map inc [1 2 3]))))
    (is (= [1 3] (vec (filter odd? [1 2 3 4]))))
    (is (= [[:b 2]] (vec (filter (fn [[k v]] (> v 1)) {:a 1 :b 2}))))
    (is (= #{2 3 4} (set (map inc #{1 2 3}))))
    (is (= [\a \b] (vec (take 2 "abc"))))   ;; a string's elements are chars (UP1 A1)
    (is (= [3] (vec (drop 2 [1 2 3]))))
    (is (= [] (vec (drop 5 [1 2 3]))))
    (is (= [1 2 3 4 5] (vec (concat [1 2] (list 3) [4 5]))))
    (is (= [1 1 2 2] (vec (mapcat (fn [x] [x x]) [1 2]))))
    (is (= [1 0 2 0 3] (vec (interpose 0 [1 2 3]))))
    (is (= [[1 2] [3 4]] (vec (partition 2 [1 2 3 4 5]))))
    (is (= [[1 2] [3 4] [5]] (vec (partition-all 2 [1 2 3 4 5]))))
    (is (= [1 2 3] (vec (distinct [1 2 1 3 2]))))
    (is (= [1 2 1 3] (vec (dedupe [1 1 2 1 3 3]))))
    (is (= [[0 1] [2 3] [4]] (vec (sequence (partition-all 2) (range 5)))))
    (is (= 10000 (count (map inc (vec (range 10000))))))
    (is (= 500500 (reduce + (map inc (range 1000))))))
  (testing "seq fns answer seqs, empty ones included"
    (is (seq? (map inc [1 2 3])))
    (is (not (vector? (map inc [1 2 3]))))
    (is (seq? (take 2 [1 2 3])))
    (is (seq? (drop 1 [1 2 3])))
    (is (seq? (first (partition 2 [1 2 3 4]))))
    (is (seq? (sequence (filter even?) [1 3 5])))
    (is (nil? (seq (map inc nil))))
    (is (nil? (next (take 1 [1]))))
    (is (= false (nth (map identity [false 1 2]) 0)))))

(deftest realization-inside-try
  (testing "a raise while realizing surfaces where the seq is read, not where it was built"
    (let [s (try (map (fn [x] (throw (ex-info "boom" {}))) [1]) (catch :default e :caught-at-construction))]
      ;; the try around construction caught nothing: s is the (unrealized) seq
      (is (seq? s))
      (is (= :caught-at-read (try (doall s) :no-raise (catch :default e :caught-at-read))))))
  (testing "a raise inside the try that realizes is caught there"
    (is (= :caught (try (doall (map (fn [x] (throw (ex-info "boom" {}))) [1])) (catch :default e :caught)))))
  (testing "an element whose realization raised is not kept: the next read raises again"
    (let [s (map (fn [x] (throw (ex-info "boom" {}))) [1])]
      (is (= [:c :c] [(try (first s) (catch :default e :c)) (try (first s) (catch :default e :c))]))))
  (testing "finally runs when realization inside the try raises"
    (let [log (atom [])]
      (try (try (doall (map (fn [x] (throw (ex-info "boom" {}))) [1]))
                (finally (swap! log conj :finally)))
           (catch :default e (swap! log conj :caught)))
      (is (= [:finally :caught] @log)))))

(deftest realized-reads-the-flag
  (is (= false (realized? (map inc [1 2 3]))))
  (is (= [false true] (let [s (map inc [1 2 3])] [(realized? s) (do (doall s) (realized? s))])))
  (is (= false (realized? (lazy-seq (cons 1 nil)))))
  (is (= true (let [s (lazy-seq (cons 1 nil))] (first s) (realized? s))))
  (is (= :thrown (try (realized? 1) (catch :default e :thrown)))))

(deftest counts-read-as-clojure
  ;; take / drop / repeatedly / drop-last count as Clojure's (pos? n) / (dec n) steps do: ceil(n), NaN as 0, ##Inf
  ;; as no end
  (is (= [1 2] (vec (take 1.5 [1 2 3]))))
  (is (= [1 2] (vec (take 2.0 [1 2 3]))))
  (is (= [] (vec (take -0.5 [1 2]))))
  (is (= [] (vec (take ##NaN [1 2]))))
  (is (= [0 1] (vec (take 1.5 (range)))))
  (is (= [1 2] (vec (take ##Inf [1 2]))))
  (is (= 7 (count (take (/ 1.0 0.0) (range 7)))))
  (is (= [3] (vec (drop 1.5 [1 2 3]))))
  (is (= [5] (vec (drop 2.5 (map inc [1 2 3 4])))))
  (is (= [1 2] (vec (drop ##NaN [1 2]))))
  (is (= [] (vec (drop ##Inf (map inc [1 2])))))
  (is (= [1] (vec (drop-last 1.5 [1 2 3]))))
  (is (= 2 (count (repeatedly 1.5 (fn [] 0))))))

(deftest apply-reads-only-what-the-call-needs
  ;; Clojure's RestFn.applyTo: the fixed params are read, the rest handed over unrealized
  (is (= [0 1 2] (vec (take 3 (apply (fn [& xs] xs) (range))))))
  (is (= [100 0 [1 2]] (apply (fn [a b & r] [a b (vec (take 2 r))]) 100 (range))))
  (is (= [1 [2 3]] (apply (fn [a & r] [a (vec (take 2 r))]) 1 2 3 (range))))
  (is (nil? (apply (fn [a b & r] r) [1 2])))
  (is (= [1 1 1] (vec (take 3 (apply concat (repeat [1]))))))
  (is (= [9 0 0 0 0] (vec (take 5 (apply concat [9] (repeat [0]))))))
  ;; apply concat over four or more colls is lazy too: no coll's items are read at the call
  (is (= 0 (let [a (atom 0)] (apply concat [[1] [2] [3] (map (fn [x] (swap! a inc) x) [4 5])]) @a)))
  (is (= [1 2 3 4 5] (vec (apply concat [[1] [2] [3] (map identity [4 5])])))))

(def a4-nats (lazy-cat [0] (map inc a4-nats)))
(def a4-fib (lazy-cat [0 1] (map + (rest a4-fib) a4-fib)))

(deftest lazy-cat-reads-each-coll-when-reached
  (is (= [0 1 2 3] (vec (lazy-cat [0 1] [2 3]))))
  (is (= 0 (let [a (atom 0)] (lazy-cat (do (swap! a inc) [1]) [2]) @a)))
  (is (= [0 1 2 3 4] (vec (take 5 a4-nats))))
  (is (= [0 1 1 2 3 5 8 13 21 34] (vec (take 10 a4-fib)))))

(deftest realizing-a-non-seqable-raises-catchably
  ;; Clojure's seq raises IllegalArgumentException "Don't know how to create ISeq from: …" where the seq is read.
  ;; Before: program-runtime.wat $pitems' `unreachable` — a trap no try could catch
  (is (= :caught (try (doall (map inc 5)) :no-raise (catch :default e :caught))))
  (is (= :caught (try (vec (filter odd? 5)) :no-raise (catch :default e :caught))))
  (is (= :caught (try (seq 5) :no-raise (catch :default e :caught))))
  ;; mapcat realizes at construction (apply concat), so it raises at the call
  (is (= :caught (try (mapcat identity 5) :no-raise (catch :default e :caught))))
  ;; map reads nothing at construction: the raise waits for the read
  (is (seq? (try (map inc 5) (catch :default e :caught)))))

(deftest the-chunk-model
  ;; the seq of a vector or a finite range is chunked (32 items a step), a list's is not; the chunk API reads it
  (is (chunked-seq? (seq [1 2 3])))
  (is (chunked-seq? (seq (range 1 50))))
  (is (not (chunked-seq? (seq (list 1 2 3)))))
  (is (not (chunked-seq? (map inc [1 2]))))
  (is (chunked-seq? (seq (map inc [1 2]))))
  (is (= 32 (count (chunk-first (seq (vec (range 100)))))))
  (is (= [32 0 31 32] (let [s (seq (vec (range 50))) c (chunk-first s)] [(count c) (nth c 0) (nth c 31) (first (chunk-rest s))])))
  (is (= [32 33 34 35 36 37 38 39] (vec (chunk-first (chunk-rest (seq (vec (range 40))))))))
  (is (= [1] (let [cb (chunk-buffer 4)] (chunk-append cb 1) (chunk-first (chunk-cons (chunk cb) nil)))))
  (is (nil? (let [cb (chunk-buffer 2)] (chunk-append cb 1) (chunk-next (chunk-cons (chunk cb) nil)))))
  (is (= [] (let [cb (chunk-buffer 2)] (chunk-append cb 1) (vec (chunk-rest (chunk-cons (chunk cb) nil))))))
  (testing "rest / drop of a vector stay chunked: the rest of the first chunk is one step"
    (is (= 31 (a4-count (fn [g] (first (map g (rest (vec (range 100)))))))))
    (is (= 31 (a4-count (fn [g] (first (map g (drop 1 (vec (range 100))))))))))
  (testing "seq / rest / next of a vector answer its items"
    (is (= [1 2 3] (vec (seq [1 2 3]))))
    (is (= [2 3] (vec (rest [1 2 3]))))
    (is (= [2 3] (vec (next [1 2 3]))))
    (is (nil? (next [1])))
    (is (nil? (seq [])))
    (is (= 100 (count (seq (vec (range 100)))))))
  (testing "a vector's seq is counted, as Clojure's ChunkedSeq is; a map output's chunked cons is not"
    (is (counted? (seq [1 2])))
    (is (counted? (rest [1 2 3])))
    (is (not (counted? (seq (map inc [1 2])))))))

(deftest for-is-lazy
  ;; Clojure's for: a lazy seq, its body run when an element is read; :let / :when / :while as Clojure's
  (is (= [0 1 2] (vec (take 3 (for [x (range)] x)))))
  (is (seq? (for [x [1 2]] x)))
  (is (= 0 (let [a (atom 0)] (for [x [1 2 3]] (swap! a inc)) @a)))
  (is (= 32 (a4-count (fn [g] (first (for [x (vec (range 100))] (g x)))))))
  (is (= [[0 :a] [0 :b] [1 :a] [1 :b]] (vec (for [x (range 2) y [:a :b]] [x y]))))
  (is (= [0 2 4] (vec (for [x (range 6) :when (even? x)] x))))
  (is (= [0 1 2] (vec (for [x (range 10) :while (< x 3)] x))))
  (is (= [1 3] (vec (for [x (range 10) :when (odd? x) :while (< x 5)] x))))
  (is (= [1] (vec (for [x [2 1] :when (odd? x) :while (< x 2)] x))))
  (is (= [0 1 2 3 4] (vec (for [x (range 10) :let [y (* x 2)] :while (< y 10)] x))))
  (is (= [3 7] (vec (for [[a b] [[1 2] [3 4]]] (+ a b)))))
  (is (= [[1 :a] [1 :b]] (vec (for [x [0 1] :when (odd? x) y [:a :b]] [x y]))))
  (is (= [[0 0] [1 0] [1 1]] (vec (take 3 (for [x (range) y (range (inc x))] [x y])))))
  (is (= [10 20] (vec (for [x [1 2] :let [{:keys [y]} {:y (* x 10)}]] y)))))

(deftest syntax-quote-splice-is-seqd
  ;; Clojure expands a spliced list template to (seq (concat …)): building it realizes the first element — a lazy
  ;; splice's first chunk — and a template that splices only empties is nil (corpus row c0170)
  (is (= [1 2] (let [log (atom []) f (fn [x] (swap! log conj x) x) form `(~@(map f [1 2]) z)] @log)))
  (is (nil? `(~@[])))
  ;; with a symbol in head position, building realizes only it; reading past it realizes one chunk (c0167's count)
  (is (= 0 (let [n (atom 0) form `(a ~@(map (fn [x] (swap! n inc) x) (range 1000)))] @n)))
  (is (= 32 (let [n (atom 0) form `(a ~@(map (fn [x] (swap! n inc) x) (range 1000)))] (doall (take 3 form)) @n))))

(deftest templates-and-counts
  (testing "a vector or set template with a splice realizes it as it is built (Clojure's apply vector / hash-set)"
    (is (= [1 2] (let [log (atom []) f (fn [x] (swap! log conj x) x) form `[a ~@(map f [1 2])]] @log)))
    (is (= [1 2] (let [log (atom []) f (fn [x] (swap! log conj x) x) form `#{a ~@(map f [1 2])}] (vec (sort @log)))))
    (is (= 3 (count `[a ~@[1 2]])))
    (is (= 3 (count `#{a ~@[1 2]}))))
  (testing "repeat reads its count as Clojure's Repeat: truncated; nil or a non-number raises at the call"
    (is (= [:a :a :a] (vec (repeat 3.99 :a))))
    (is (= :raised (try (repeat nil :a) :no-raise (catch :default e :raised))))
    (is (= :raised (try (repeat "x" :a) :no-raise (catch :default e :raised)))))
  (testing "a range past 2^20 numbers is read a chunk at a time"
    (is (= 2 (first (sequence (map inc) (range 1 100000000000)))))
    (is (= [5 6 7] (vec (take 3 (drop 5 (range 100000000000))))))
    (is (= 32 (a4-count (fn [g] (first (map g (range 10000000))))))))
  (testing "a range up to 2^20 numbers is unchanged"
    (is (= 4950 (reduce + (range 100))))
    (is (= [0 2 4] (vec (range 0 6 2))))))

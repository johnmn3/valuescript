(ns pkt-b3-fixes-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 packets B3 / C5, work 2c — clojure.core bodies (core.vs, the work's marker section and the bodies corrected in
;; place) that answered otherwise than Clojure on the board's value / throw reds (the previous landing's results.tsv:
;; fail-value, fail-threw, fail-nothrow). Every expectation is JVM Clojure 1.12's, the corpus's oracle. `is` does not
;; catch an exception here, so anything that may throw is wrapped in a try that answers a tag.

;; aget of an array past its bounds: the JVM's ArrayIndexOutOfBoundsException (answered nil before: c5929 c5931 c5935)
(deftest aget-out-of-bounds
  (is (= 0 (aget (int-array 3) 1)))
  (is (= 7 (let [a (long-array 3)] (aset a 2 7) (aget a 2))))
  (is (= :aioobe (try (aget (int-array 3) 5) (catch ArrayIndexOutOfBoundsException _ :aioobe))))
  (is (= "Index 5 out of bounds for length 3"
         (try (aget (int-array 3) 5) (catch ArrayIndexOutOfBoundsException e (ex-message e)))))
  (is (= "Index -1 out of bounds for length 3"
         (try (aget (double-array 3) -1) (catch ArrayIndexOutOfBoundsException e (ex-message e)))))
  (is (= :ioobe (try (aget (long-array 2) 2) (catch IndexOutOfBoundsException _ :ioobe))))
  (is (= :outer (try (try (aget (double-array 3) 5) (catch NullPointerException _ :npe)) (catch Throwable _ :outer)))))

;; coll? seqable? associative? counted? ifn? of a host object this leg holds as a :vs-type map — an ExceptionInfo, a
;; runtime raise, a UUID, a delay, a Reduced, a TaggedLiteral: none is a Clojure collection, none an IFn (answered true
;; before: c5660-c5664, c2839); a promise is an IFn (it delivers); a map and a record answer as collections
(defrecord PredRec [a])
(deftest host-object-predicates
  (let [e (ex-info "x" {:a 1})]
    (is (= [false false false false false] [(coll? e) (seqable? e) (associative? e) (counted? e) (ifn? e)])))
  (let [e (try (nth [] 5) (catch IndexOutOfBoundsException x x))]
    (is (= [false false false] [(coll? e) (counted? e) (ifn? e)])))
  (let [u (random-uuid)]
    (is (= [false false false false false] [(coll? u) (seqable? u) (associative? u) (counted? u) (ifn? u)])))
  (let [d (delay 1)]
    (is (= [false false false] [(coll? d) (seqable? d) (ifn? d)])))
  (is (= [false false] [(coll? (reduced 1)) (ifn? (reduced 1))]))
  (is (= [false false] [(coll? (tagged-literal 'a 1)) (counted? (tagged-literal 'a 1))]))
  (is (= [false true] [(coll? (promise)) (ifn? (promise))]))
  (is (= [true true true true true] [(coll? {:a 1}) (seqable? {:a 1}) (associative? {:a 1}) (counted? {:a 1}) (ifn? {:a 1})]))
  (let [r (->PredRec 1)]
    (is (= [true true true true] [(coll? r) (seqable? r) (associative? r) (counted? r)]))))

;; with-meta of a lazy seq realizes its first step, as LazySeq.withMeta's (new LazySeq meta (seq)) does — and only that
;; step (unrealized before: c2216)
(deftest with-meta-realizes-a-lazy-seq
  (let [ls (lazy-seq [1 2])
        l2 (with-meta ls {:k 9})]
    (is (= [true true {:k 9} true] [(realized? ls) (realized? l2) (meta l2) (= [1 2] l2)])))
  (let [n (atom 0)
        l (lazy-seq (swap! n inc) (cons 1 (lazy-seq (swap! n inc) nil)))]
    (with-meta l {:k 1})
    (is (= 1 @n)))
  (is (= [{:k 2} [1 2 3]] (let [l (with-meta (map inc (range)) {:k 2})] [(meta l) (vec (take 3 l))]))))

;; empty of anything that is no collection — a string, a symbol, a keyword, a number, a char, nil — is nil, Clojure's
;; (when (instance? IPersistentCollection coll) …) (a string or a symbol could answer #{} before: a flag byte read
;; unchecked); a collection its empty kind, a sorted one sorted
(deftest empty-of-a-non-collection
  (is (= [nil nil nil nil nil nil] [(empty "abc") (empty 'a) (empty :k) (empty 1) (empty nil) (empty \a)]))
  (is (= [[] {} #{} () ()] [(empty [1]) (empty {:a 1}) (empty #{1}) (empty '(1)) (empty (map inc [1]))]))
  (is (= [true true true] [(sorted? (empty (sorted-map 1 2))) (sorted? (empty (sorted-set 1))) (set? (empty (sorted-set 1)))])))

;; nth of a string past its end: String.charAt's StringIndexOutOfBoundsException, an IndexOutOfBoundsException (the
;; bare IndexOutOfBoundsException before, which a StringIndexOutOfBoundsException catch let through: c6283's nth and
;; .charAt parts — the analyzer lowers a String's .charAt to nth)
(deftest nth-of-a-string-out-of-range
  (is (= \c (nth "abc" 2)))
  (is (= :sioobe (try (nth "abc" 5) (catch StringIndexOutOfBoundsException _ :sioobe) (catch Throwable _ :other))))
  (is (= :sioobe (try (nth "abc" -1) (catch StringIndexOutOfBoundsException _ :sioobe) (catch Throwable _ :other))))
  (is (= :ioobe (try (nth "abc" 3) (catch IndexOutOfBoundsException _ :ioobe) (catch Throwable _ :other))))
  (is (= :nf (nth "abc" 9 :nf))))

;; a future whose body throws: making it throws nothing; every deref throws java.util.concurrent.ExecutionException, the
;; body's throwable its cause, as FutureTask.get does (the body's exception escaped `future` itself before: c6287)
(deftest failed-future-derefs-an-execution-exception
  (let [f (try (future (throw (ex-info "boom" {:a 1}))) (catch Throwable _ :made-threw))]
    (is (not= :made-threw f))
    (is (= :ee (try @f (catch java.util.concurrent.ExecutionException _ :ee) (catch Throwable _ :other))))
    (is (= ["boom" {:a 1}] (try @f (catch Exception e [(ex-message (ex-cause e)) (ex-data (ex-cause e))]) (catch Throwable _ :other))))
    (is (= true (try (realized? f) (catch Throwable _ :other))))
    ;; a future is no delay: delay? is false and force hands it back (Clojure's (if (delay? x) (deref x) x))
    (is (= [false true] (try [(delay? f) (identical? f (force f))] (catch Throwable _ :other)))))
  (is (= :ee (try (deref (future (throw (ex-info "x" {}))) 100 :timeout)
                  (catch java.util.concurrent.ExecutionException _ :ee)
                  (catch Throwable _ :other))))
  (is (= 3 @(future (+ 1 2)))))

;; vec of a vector that carries metadata: Clojure's (with-meta coll nil) — the same items without it, the original
;; keeping its own (the vector came back with its meta before: c2217); without metadata the vector itself
(deftest vec-drops-a-vectors-meta
  (let [v (with-meta [1 2] {:k 9})
        w (vec v)]
    (is (= [nil [1 2] {:k 9}] [(meta w) w (meta v)])))
  (let [v [1 2]]
    (is (identical? v (vec v)))))

;; subvec is a new vector without metadata, the full range too (the full-range subvec kept the source's meta before:
;; c2058)
(deftest full-range-subvec-sheds-meta
  (let [v (with-meta [1 2 3] {:a 1})]
    (is (= [nil [1 2 3]] [(meta (subvec v 0 3)) (subvec v 0 3)]))
    (is (= [nil [2 3]] [(meta (subvec v 1)) (subvec v 1)]))
    (is (= {:a 1} (meta v)))))

;; drop of a vector with a count past the int range: Clojure 1.12's IDrop arm casts (Math/ceil n) to .drop's int —
;; past the long range the IllegalArgumentException "Value out of range for long: <Double.toString>", past the int range
;; the ArithmeticException "integer overflow" (() before: c6705); a lazy seq drops everything, a small count as before
(deftest drop-a-vector-past-the-int-range
  (is (= ["Value out of range for long: 1.0E30" "Value out of range for long: Infinity"]
         (mapv (fn [n] (try (doall (drop n [1 2])) (catch IllegalArgumentException e (ex-message e)) (catch Throwable _ :other)))
               [1e30 ##Inf])))
  (is (= ["integer overflow" "integer overflow"]
         (mapv (fn [n] (try (doall (drop n [1 2])) (catch ArithmeticException e (ex-message e)) (catch Throwable _ :other)))
               [1e10 2147483647.5])))
  (is (= [() [3] [1 2 3]] [(doall (drop 1e30 (map inc [1 2]))) (vec (drop 1.5 [1 2 3])) (vec (drop -1 [1 2 3]))])))

;; a refusal names its receiver's class: a fn is refused as a fn, never as a set (the class-name helper read a stray
;; byte of any value no earlier arm named as a set's flag)
(deftest refusal-names-a-fn-as-no-set
  (is (= [:cce :iae] [(try (pop! (fn [] 1)) (catch ClassCastException _ :cce) (catch Throwable _ :other))
                      (try (find (fn [] 1) 1) (catch IllegalArgumentException _ :iae) (catch Throwable _ :other))]))
  (is (nil? (re-find #"Set" (try (pop! (fn [] 1)) (catch Throwable e (ex-message e)))))))

;; aget reads a number index in range at once (a float truncated, as the JVM's (int i)) and asks the array's length
;; only of a falsy answer: past the end still refuses, a fraction past the end too
(deftest aget-reads-a-number-index-at-once
  (is (= [7 7 7 2.5] (let [a (long-array 3) d (double-array 2)] (aset a 1 7) (aset d 1 2.5) [(aget a 1) (aget a 1.0) (aget a 1.9) (aget d 1)])))
  (is (= ["Index 3 out of bounds for length 3" "Index 2 out of bounds for length 2"]
         [(try (aget (long-array 3) 3.5) (catch ArrayIndexOutOfBoundsException e (ex-message e)) (catch Throwable _ :other))
          (try (aget (double-array 2) 2) (catch ArrayIndexOutOfBoundsException e (ex-message e)) (catch Throwable _ :other))])))

;; an index or a count of every number class (UP1 A2: a BigInt, a ratio and a BigDecimal are their own classes): an
;; index is RT.longCast's (a ratio's or a BigDecimal's integer part) narrowed to int, a count read as its double, as
;; Clojure's (pos? n) / (Math/ceil n) read it — MEASURED on JVM Clojure 1.12.0
(deftest an-index-or-count-of-every-number-class
  (is (= [[0 1] [0 1] [0 1]] [(subvec [0 1 2] 0 2N) (subvec [0 1 2] 0 5/2) (subvec [0 1 2] 0 2.5M)]))
  (is (= "integer overflow" (try (subvec [0 1 2] 0 30000000000N) (catch ArithmeticException e (ex-message e)) (catch Throwable _ :other))))
  (is (= ['(3) () '(3) '(1 2) '(1 2)] [(drop 2N [1 2 3]) (drop 5/2 [1 2 3]) (drop 1.5M [1 2 3]) (take 2N [1 2 3]) (take 3/2 [1 2 3])]))
  (is (= "integer overflow" (try (doall (drop 3000000000N [1 2 3])) (catch ArithmeticException e (ex-message e)) (catch Throwable _ :other)))))

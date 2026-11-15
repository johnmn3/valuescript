(ns swap-escape-test
  (:require [clojure.test :refer [deftest is testing]]))

;; A committed swap! releases what the old version no longer shares with the new one (the retire), but never a block
;; user code can still reach. Besides deref, a watch, reset! and compare-and-set!, the swap protocol hands user code
;; swap!'s own return value, the swap fn's argument and the validator's, and it writes whatever the swap fn answers —
;; which may be, or share, a value the program holds, as may a big string a swap writes (retire.vs, THE SWAP
;; PROTOCOL'S OWN TRAFFIC). Each test below holds such a version or value, churns the atom with 3,000 writes — every
;; write's released path copy is taken by the next — and reads what it holds back whole.

(defn- table [n] (zipmap (range n) (range n)))

(defn- churn! [a n] (dotimes [i n] (swap! a assoc (mod i 300) (mod i 1000))))

(defn- whole? [m n] (and (= n (count m)) (every? (fn [i] (contains? m i)) (range n))))

;; a big string: a class-15 STRING_LEAF (past 10,216 B), the one value kind the retire releases (the owned-blob rule)
(def blob-size 12000)
(def base (apply str (repeat blob-size "b")))
(defn- blob [i] (str base i))
(defn- blob-of? [s i] (and (string? s) (= (+ blob-size (count (str i))) (count s)) (= (str i) (subs s blob-size))))
;; 50 more big strings: a released one's space is taken by one of them
(defn- reuse! [] (dotimes [i 50] (blob (+ 900000 i))))

(deftest a-held-swap!-result-survives-later-writes
  (let [a (atom (table 300))
        _ (churn! a 10)
        v (swap! a assoc 0 :first)]
    (churn! a 3000)
    (is (whole? v 300))
    (is (= :first (get v 0)))
    (is (= 299 (get v 299)))))

(deftest every-swap!-result-a-loop-keeps-stays-whole
  (let [a (atom (table 100))
        results (mapv (fn [i] (swap! a assoc (mod i 100) (- i))) (range 1000))]
    (dotimes [i 3000] (swap! a assoc (mod i 100) i))
    (is (every? (fn [m] (whole? m 100)) results))
    (is (= -999 (get (peek results) 99)))
    (is (= -500 (get (nth results 500) 0)))))

(deftest a-swap-fn-that-embeds-its-argument
  (let [a (atom (table 300))]
    (churn! a 10)
    (swap! a (fn [m] {:prev m :n 1}))
    (dotimes [i 3000] (swap! a update :n inc))
    (let [prev (:prev @a)]
      (is (whole? prev 300))
      (is (= 299 (get prev 299)))
      (is (= 3001 (:n @a))))))

(deftest a-swap-fn-that-embeds-a-version-derived-from-its-argument
  (let [a (atom (table 300))]
    (churn! a 10)
    (swap! a (fn [m] (assoc m :snap (dissoc m 7))))
    (churn! a 3000)
    (let [snap (:snap @a)]
      (is (whole? (assoc snap 7 7) 300))
      (is (not (contains? snap 7)))
      (is (= 299 (count snap))))))

(deftest a-swap-fn-that-stores-its-argument-in-another-atom
  (let [a (atom (table 300))
        kept (atom nil)]
    (churn! a 10)
    (swap! a (fn [m] (reset! kept m) (assoc m 1 :x)))
    (churn! a 3000)
    (is (whole? @kept 300))
    (is (not= :x (get @kept 1)))))

(deftest a-swap-fn-that-stores-its-argument-in-a-volatile
  (let [a (atom (table 300))
        kept (volatile! nil)]
    (churn! a 10)
    (swap! a (fn [m] (vreset! kept m) (assoc m 2 :y)))
    (churn! a 3000)
    (is (whole? @kept 300))
    (is (not= :y (get @kept 2)))))

(deftest a-validator-that-keeps-the-new-value
  (let [a (atom (table 300))
        seen (atom nil)]
    (churn! a 10)
    (set-validator! a (fn [v] (reset! seen v) true))
    (swap! a assoc 3 :v)
    (set-validator! a nil)
    (churn! a 3000)
    (is (whole? @seen 300))
    (is (= :v (get @seen 3)))))

;; a validator is handed the new value before the write; one that keeps it and then rejects it holds a value no
;; version of the atom is — sharing every node of the version the atom keeps
(deftest a-validator-that-keeps-the-value-it-rejects
  (let [a (atom (table 300))
        seen (atom nil)]
    (churn! a 10)
    ;; accepts the version the atom holds at install (Clojure's set-validator! validates it first) and rejects the swapped one
    (set-validator! a (fn [v] (reset! seen v) (not= :w (get v 4))))
    (is (= :rejected (try (swap! a assoc 4 :w) (catch Exception e :rejected))))
    (is (= 4 (get @a 4)) "a rejected swap! leaves the old version")
    (set-validator! a nil)
    (churn! a 3000)
    (is (whole? @seen 300))
    (is (= :w (get @seen 4)))))

;; Clojure's set-validator! throws IllegalStateException at install when the current value fails the validator
(deftest set-validator!-refuses-a-validator-the-current-value-fails
  (let [a (atom (table 300))]
    (is (= :rejected (try (set-validator! a (fn [_] false)) :installed (catch Exception e :rejected))))
    (is (nil? (get-validator a)) "nothing was installed")
    (is (= 300 (count @a)))))

;; a swap fn that throws after keeping its argument, or throws it: the swap writes nothing, and the version stays the
;; atom's — until later writes, which must not release it
(deftest a-swap-fn-that-keeps-its-argument-and-throws
  (let [a (atom (table 300))
        kept (atom nil)]
    (churn! a 10)
    (is (= :caught (try (swap! a (fn [m] (reset! kept m) (throw (ex-info "no" {})))) (catch Exception e :caught))))
    (churn! a 3000)
    (is (whole? @kept 300))))

(deftest a-swap-fn-that-throws-its-argument
  (let [a (atom (table 300))]
    (churn! a 10)
    (let [d (try (swap! a (fn [m] (throw (ex-info "no" {:m m})))) (catch Exception e (ex-data e)))]
      (churn! a 3000)
      (is (whole? (:m d) 300)))))

;; a swap fn that answers a value the program holds: the atom's line then shares the program's nodes
(deftest a-swap-fn-that-returns-a-held-value
  (let [h (table 300)
        a (atom {})]
    (swap! a (fn [_] h))
    (churn! a 3000)
    (is (whole? h 300))
    (is (= 299 (get h 299)))))

(def defaults (table 300))
(deftest a-swap-fn-that-merges-into-held-defaults
  (let [a (atom {})]
    (swap! a (fn [m] (merge defaults m)))
    (churn! a 3000)
    (is (whole? defaults 300))))

;; a big string the program holds, written by a swap and removed by a later one: the owned-blob rule would release
;; it; the swap's WRITE WINDOW tells it from one the swap made (program-runtime.wat)
(deftest a-held-big-string-written-and-removed
  (let [s (blob 1)
        a (atom {})]
    (swap! a assoc :k s)
    (swap! a dissoc :k)
    (reuse!)
    (is (blob-of? s 1))))

(deftest a-held-big-string-written-by-a-swap-fn
  (let [s (blob 2)
        a (atom {:x 1})]
    (swap! a (fn [m] (assoc m :k s)))
    (swap! a dissoc :k)
    (reuse!)
    (is (blob-of? s 2))))

(deftest a-held-big-string-conjed-in-an-entry
  (let [s (blob 3)
        a (atom {})]
    (swap! a conj [:k s])
    (swap! a dissoc :k)
    (reuse!)
    (is (blob-of? s 3))))

;; conj of a map writes its entries' values, and conj of a map overwrites them (conj_map_test.vs)
(deftest a-held-big-string-conjed-in-a-map
  (let [s (blob 11)
        a (atom {})]
    (swap! a conj {:k s})
    (swap! a conj {:k 0})
    (reuse!)
    (is (blob-of? s 11))
    (is (= {:k 0} @a))))

;; a big string made inside the window but kept elsewhere by a store the window saw: memoize's cache, a nested swap!,
;; a delay, a lazy seq's realization
(deftest a-fresh-big-string-a-memoized-fn-keeps
  (let [mk (memoize (fn [i] (blob i)))
        a (atom {})]
    (swap! a assoc :k (mk 4))
    (swap! a dissoc :k)
    (reuse!)
    (is (blob-of? (mk 4) 4))))

(deftest a-fresh-big-string-a-nested-swap-keeps
  (let [log (atom [])
        a (atom {})]
    (swap! a assoc :k (let [s (blob 5)] (swap! log conj s) s))
    (swap! a dissoc :k)
    (reuse!)
    (is (blob-of? (first @log) 5))))

(deftest a-fresh-big-string-a-delay-keeps
  (let [d (delay (blob 6))
        a (atom {})]
    (swap! a assoc :k @d)
    (swap! a dissoc :k)
    (reuse!)
    (is (blob-of? @d 6))))

(deftest a-fresh-big-string-a-lazy-seq-keeps
  (let [xs (map blob (range 7 9))
        a (atom {})]
    (swap! a assoc :k (first xs))
    (swap! a dissoc :k)
    (reuse!)
    (is (blob-of? (first xs) 7))))

;; a swap! whose value is taken writes a marked version, held or not
(deftest a-held-swap!-result-with-a-fresh-big-string
  (let [a (atom {})
        v (swap! a assoc :k (blob 10))]
    (swap! a dissoc :k)
    (reuse!)
    (is (blob-of? (:k v) 10))))

;; past the 3-arg call: a swap! of five to eight operands (its rows, prog--swap!--5..8 — before them the call walled at
;; js/Array.of) and swap! through `apply` or a value (apply's spread) — the same protocol
(deftest held-swap!-results-past-the-3-arg-call
  (let [a (atom (table 300))
        _ (churn! a 10)
        sw swap!
        u (swap! a assoc 0 :first 1 :second)
        v (apply swap! a assoc [2 :third 3 :fourth])
        w (sw a assoc 4 :fifth)]
    (churn! a 3000)
    (is (whole? u 300))
    (is (= [:first :second] [(get u 0) (get u 1)]))
    (is (whole? v 300))
    (is (= [:third :fourth] [(get v 2) (get v 3)]))
    (is (whole? w 300))
    (is (= :fifth (get w 4)))))

(deftest swap-fns-past-the-3-arg-call-that-embed-their-argument
  (let [a (atom (table 300))
        sw swap!]
    (churn! a 10)
    (swap! a (fn [m x y z] {:p1 m :n (+ x y z)}) 1 2 3)
    (apply swap! a (fn [m k v] (assoc m k (:p1 m) :n (+ (:n m) v))) [:p2 10])
    (sw a (fn [m k v w] (assoc m k (:p2 m) :n (+ (:n m) v w))) :p3 100 1000)
    (dotimes [i 3000] (swap! a update :n inc))
    (is (whole? (:p1 @a) 300))
    (is (whole? (:p2 @a) 300))
    (is (whole? (:p3 @a) 300))
    (is (= 4116 (:n @a)))))

;; the statement rewrite reads `swap!` as the core fn only: a local of that name is called
(deftest a-local-named-swap!-is-called
  (let [calls (atom 0)
        swap! (fn [a f] (reset! calls (+ @calls 10)) :mine)]
    (swap! calls inc)
    (swap! calls inc)
    (is (= 20 @calls))))

;; the statement entry writes what swap! writes, in every position the analyzer reads as a statement
(deftest statement-swaps-write-what-swap!-writes
  (let [a (atom {})
        n (atom 0)]
    (swap! a assoc :a 1)
    (when true (swap! a assoc :b 2))
    (if (pos? 1) (swap! a assoc :c 3) (swap! a assoc :c 0))
    (let [x 4] (swap! a assoc :d x))
    (doseq [k [:e :f]] (swap! n inc) (swap! a assoc k @n))
    (dotimes [i 3] (swap! n + i))
    (is (= {:a 1 :b 2 :c 3 :d 4 :e 1 :f 2} @a))
    (is (= 5 @n))))

;; (js/kr.memory_pages) — the linear memory's size in 64 KB pages. A swap! whose value nothing takes (a statement)
;; hands it to no one, so its writes still release: 20,000 such writes behind a held snapshot claim what
;; retire_escape_test measures for them (64 pages), far from the ~4,500 unreleased path copies would claim.
(deftest statement-swaps-still-release
  (let [a (atom (table 300))
        snap @a
        p0 (js/kr.memory_pages)]
    (dotimes [i 20000] (swap! a assoc (mod i 300) (mod i 1000)))
    (is (< (- (js/kr.memory_pages) p0) 160))
    (is (whole? snap 300))))

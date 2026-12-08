;; gaps: EVM-7 · constraints: EM1/C1
(ns eve-migration.calls.protocol-call-test
  "EM1 C1 (EVM-7) — a protocol call costs what a call costs: inside a defn's loop, a protocol call on a struct deftype is
   at most 2x the direct-call row of the same loop (the brief's bar: p3's P3F direct-call row), and keeps 0 B of slab.
   The receiver is a parameter here, so the row times the call and not a def read (p3 reads its receiver from a def:
   12 ns a read on the committed builder, MEASURED in the work's probe pc2.vs — itself 4x the bar).

   The miss path answers as before: a type the table holds no entry for takes the lookup (extend-type to nil, a String,
   Object / default), and Clojure's message names the method and the class (vs/test/vs/extensible_dispatch_test.vs holds
   the rest of the dispatch semantics). Expected values are Clojure 1.12's (the dispatch rows are the JVM's: a deftype's
   inline impl, extend-type of String and nil, and the default).

   RED by design on the committed builder (4fdc2474, 2026-10-19 ET): the direct row is 3 ns, the protocol row 98 ns."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.memstat :as m]))

(defprotocol R (ld [r off]) (ld0 [r]) (ld2 [r a b]))
(deftype FixT [^:int32 base ^:int32 size]
  R (ld [_ off] (+ base off)) (ld0 [_] base) (ld2 [_ a b] (+ base a b)))
(deftype MapT [base size]
  R (ld [_ off] (+ base off)) (ld0 [_] base) (ld2 [_ a b] (+ base a b)))

(defn direct [x off] (+ x off))
(defn f-empty [k] (loop [i 0] (when (< i k) (recur (inc i)))))
(defn f-direct [k] (loop [i 0 s 0] (if (< i k) (recur (inc i) (direct 3 4)) s)))
(defn f-ld [k r] (loop [i 0 s 0] (if (< i k) (recur (inc i) (ld r 3)) s)))
(defn f-ld0 [k r] (loop [i 0 s 0] (if (< i k) (recur (inc i) (ld0 r)) s)))
(defn f-ld2 [k r] (loop [i 0 s 0] (if (< i k) (recur (inc i) (ld2 r 3 4)) s)))

(def n 200000)
(defn- now [] (System/nanoTime))
(defn- median3 [a b c] (nth (sort [a b c]) 1))
(defn- per-iter
  "ns an iteration of (f): the median of three runs"
  [f]
  (let [t (fn [] (let [t0 (now)] (f) (quot (- (now) t0) n)))]
    (median3 (t) (t) (t))))
(defn- kept-per-iter
  "slab bytes (f) keeps, an iteration"
  [f]
  (m/lap!)
  (f)
  (let [[a fr] (m/lap-bytes (m/lap!))] (quot (- a fr) n)))

(def fr (FixT. 1000 2000))
(def mr (MapT. 1000 2000))

(deftest the-calls-answer
  (is (= 1003 (f-ld 10 fr)))
  (is (= 1000 (f-ld0 10 fr)))
  (is (= 1007 (f-ld2 10 fr)))
  (is (= 1003 (f-ld 10 mr)))
  (is (= 1007 (f-ld2 10 mr))))

(deftest a-protocol-call-is-within-2x-a-direct-call
  (let [d (per-iter #(f-direct n))
        bar (* 2 (max d 1))]
    (testing "one argument after the receiver, a fixed-layout deftype"
      (let [p (per-iter #(f-ld n fr))]
        (is (<= p bar) (str "protocol call " p " ns an iteration, direct " d " ns: over 2x"))))
    (testing "the receiver alone"
      (let [p (per-iter #(f-ld0 n fr))]
        (is (<= p bar) (str "protocol call/0 " p " ns an iteration, direct " d " ns: over 2x"))))
    (testing "a map deftype"
      (let [p (per-iter #(f-ld n mr))]
        (is (<= p bar) (str "protocol call, map deftype " p " ns an iteration, direct " d " ns: over 2x"))))))

(deftest a-protocol-call-keeps-nothing
  (is (= 0 (kept-per-iter #(f-ld n fr))) "a call through the table keeps slab")
  (is (= 0 (kept-per-iter #(f-ld2 n fr))) "a three-argument call through the table keeps slab"))

;; THE MISS PATH: no table entry — the lookup, as before
(extend-type String R (ld [s off] (+ (count s) off)) (ld0 [s] (count s)) (ld2 [s a b] [s a b]))
(extend-type nil R (ld [_ off] [:nil off]) (ld0 [_] :nil) (ld2 [_ a b] [:nil a b]))
(extend-protocol R Object (ld [_ off] [:default off]) (ld0 [_] :default) (ld2 [_ a b] [:default a b]))
(defprotocol Q (q [x a]))
(deftype Bare [])

(deftest the-miss-path-answers-as-before
  (is (= 8 (ld "hello" 3)))
  (is (= [:nil 3] (ld nil 3)))
  (is (= :nil (ld0 nil)))
  (is (= [:default 3] (ld 42 3)))
  (is (= [:default 3 4] (ld2 :k 3 4)))
  (is (= ["s" 1 2] (ld2 "s" 1 2)))
  (is (thrown-with-msg? IllegalArgumentException #"No implementation of method: :q of protocol: #'eve-migration.calls.protocol-call-test/Q found for class"
                        (q (Bare.) 1))))

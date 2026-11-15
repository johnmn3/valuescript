(ns mutable-fields-test
  "RAM-03, C6 — a deftype field marked `^:mutable`, `^:volatile-mutable`
   or `^:unsynchronized-mutable` is held in a cell: `(set! f v)` in a method body persists on the instance and later method
   calls read the new value, for one and for several such fields.

   Contract: Clojure's `deftype` docstring (core.vs): \"Fields can be qualified with the metadata :volatile-mutable true or
   :unsynchronized-mutable true, at which point (set! afield aval) will be supported in method bodies\"; VSv1
   `src/vs/analyzer.js:2990-3022@1b37d45e` (field metadata `:mutable` -> the descriptor), `src/vs/runtime.js:6546-6560`
   (`fieldMut` -> `fd.mutable`), `deftype_test.js:124-137`. ValueScript keeps accepting the ClojureScript spelling `^:mutable`
   (VSv1 did; vs/docs/semantics.md \"Deftype fields: mutability and visibility\").

   Not a test of it: test/vs/mutable_deftype_test.vs T3.2 (construction and a read through a method) passes without any
   persistence."
  (:require [clojure.test :refer [deftest is are]]))

(deftype CounterM [^:mutable n] Object (inc! [this] (set! n (inc n)) n) (get-n [this] n))
(deftype CounterV [^:volatile-mutable n] Object (inc! [this] (set! n (inc n)) n) (get-n [this] n))
(deftype CounterU [^:unsynchronized-mutable n] Object (inc! [this] (set! n (inc n)) n) (get-n [this] n))

(deftype PairM [^:mutable a ^:mutable b] Object (set-both! [this x y] (set! a x) (set! b y)) (sum [this] (+ a b)))
(deftype PairV [^:volatile-mutable a ^:volatile-mutable b] Object (set-both! [this x y] (set! a x) (set! b y)) (sum [this] (+ a b)))
(deftype PairU [^:unsynchronized-mutable a ^:unsynchronized-mutable b] Object (set-both! [this x y] (set! a x) (set! b y)) (sum [this] (+ a b)))

(deftest mutable-field-persists-each-spelling
  (are [c] (do (.inc! c) (.inc! c) (= 2 (.get-n c)))
    (CounterM. 0) (CounterV. 0) (CounterU. 0)))

(deftest mutable-field-multiple-fields-each-spelling
  (are [p] (do (.set-both! p 3 4) (= 7 (.sum p)))
    (PairM. 0 0) (PairV. 0 0) (PairU. 0 0)))

(deftest two-instances-keep-their-own-cells
  (let [a (CounterM. 0) b (CounterM. 10)]
    (.inc! a) (.inc! a) (.inc! b)
    (is (= [2 11] [(.get-n a) (.get-n b)]))))

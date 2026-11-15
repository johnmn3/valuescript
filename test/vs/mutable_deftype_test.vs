(ns mutable-deftype-test
  "G3 — ^:mutable deftype fields persist (CORRECTNESS).

   VSv1 semantics: a ^:mutable deftype field is mutable — (set! field v) inside
   a method body mutates the instance's field, and the new value is visible to
   later method calls on the same instance (Clojure's :volatile-mutable /
   :unsynchronized-mutable contract).

   How VSv2 holds it: `vs-deftype` (vs/src/vs/analyzer.vs) hands the type's
   mutable field names to `expand-deftype-leg-k` (vs/src/vs/macros.vs), whose
   constructor stores each such field in a cell (`vs.core/prog-h-field-cell`);
   method bodies bind the field's cell (`-leg-field-arity*`, macros.vs) and the
   analyzer reads a bare field through it and writes `(set! f v)` into it
   (`native-cell-local`, `native-cell-set-form`), so the write persists on the
   instance. The three spellings, `(.-f inst)`, `(set! (.-f inst) v)`, keyword
   lookup and printing are test-xfail/reader-analyzer's (vs/docs/semantics.md,
   \"Deftype fields: mutability and visibility\").

   T3.1 and T3.3 assert VSv1's contract; T3.2 is the guard (construction and
   reads work without any cell).

   NOTE: deftype methods are invoked (.method instance), Clojure's rule — a
   bare (inc! c) does not resolve (\"Unable to resolve symbol: inc!\").

   Test plan: docs/test-plans/reader-analyzer-test-plan.md (G3, T3.1-T3.3)."
  (:require [clojure.test :refer [deftest is testing]]))

(deftype Counter [^:mutable n]
  Object
  (inc! [this] (set! n (inc n)) n)
  (get-n [this] n))

(deftype Pair [^:mutable a ^:mutable b]
  Object
  (set-both! [this x y] (set! a x) (set! b y))
  (sum [this] (+ a b)))

(deftest mutable-field-persists-across-calls
  (testing "T3.1: set! on a ^:mutable field persists across calls (VSv1)"
    (let [c (Counter. 0)]
      (.inc! c)
      (.inc! c)
      (is (= 2 (.get-n c))))))

(deftest mutable-field-construction-intact
  (testing "T3.2 (guard): construction and field reads work — the bug is isolated to mutation persistence"
    (is (= 5 (.get-n (Counter. 5))))))

(deftest mutable-field-multiple-fields
  (testing "T3.3: the fix is not single-field-only"
    (let [p (Pair. 0 0)]
      (.set-both! p 3 4)
      (is (= 7 (.sum p))))))

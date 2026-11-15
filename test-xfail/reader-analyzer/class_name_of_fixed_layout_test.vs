;; gaps: RAM-04 · constraints: L11/C13
(ns cnfl
  "RAM-04, C13 follow-up (the take's report of 2026-10-15, section 5.2) --
   the class a value reads as, in a program that defines a fixed-layout (`^:int32`) deftype beside a plain one. MEASURED on the committed
   builder and over the take's member link, with the section 5.2 repro `(deftype T [a]) (deftype T20 [^:int32 a])`:
   `(vs.interop/class-name-of (T. 1))` answered java.lang.Object, so `(instance? c (T. 1))` of a Class value `c` at run time was false,
   `(cast c x)` threw ClassCastException, and a genuine fixed-layout instance (`(T20. 1)`, a block of the kernel's struct genus) answered
   java.lang.Object too. The cause is two producers: (1) class-name-of had no arm for a struct block, and (2) T here IS a block: the
   reader's symbol metadata is one table keyed by the symbol's TEXT (program_runtime.vs `atm` / `symm`), so T20's `^:int32 a` marks every
   symbol `a` of the file and macros.vs -leg-slab? reads T's single field as hinted (MEASURED: `(T. 4294967297)` before T20 is even
   defined traps in `rt-struct-set-mut`, the int32 constructor). (2) is a kernel-module producer (OPEN, named in the unit's report with its
   frozen change list; symbol_meta_by_text_test.vs is its receipt and stays red until then); (1) is vs.interop's, closed here: with the
   arm, a block answers its type's class name, so the repro's T answers cnfl.T whichever representation it has.

   The expectations are JVM-measured: the first four deftests, loaded as they stand by `java -cp clojure-1.12.0.jar clojure.main`, run
   with 0 failures (the receipt is in the commit body of the unit that added them); `the-class-name-of-answers` calls vs.interop/class-name-of,
   which the JVM has no such function for -- its expectations are the JVM's `(.getName (class x))` answers, measured on the same two types."
  (:require [clojure.test :refer [deftest is]]))

(deftype T [a])
(deftype T20 [^:int32 a])

;; a Class value that reaches instance? / cast at RUN TIME (a local, a fn argument): vs.interop/instance-of? reads the instance's class name
(deftest instance-of-a-runtime-class-value
  (let [c (class (T. 1))] (is (instance? c (T. 1))))
  (let [c (class (T20. 1))] (is (instance? c (T20. 1))) (is (not (instance? c (T. 1)))))
  (is (= [true true] (map (fn [[k x]] (instance? k x)) [[(class (T. 1)) (T. 1)] [(class (T20. 1)) (T20. 1)]]))))

(deftest cast-of-a-runtime-class-value
  (let [c (class (T. 1)) x (T. 1)] (is (identical? x (cast c x))))
  (let [c (class (T20. 1)) x (T20. 1)] (is (identical? x (cast c x))))
  (is (thrown? ClassCastException (cast (class (T20. 1)) (T. 1)))))

(deftest the-name-of-the-class
  (is (= "cnfl.T" (.getName (class (T. 1)))))
  (is (= "cnfl.T20" (.getName (class (T20. 1)))))
  (is (= "T" (.getSimpleName (class (T. 1)))))
  (is (= "T20" (.getSimpleName (class (T20. 1))))))

(deftest the-static-forms-agree
  (is (instance? T (T. 1)))
  (is (instance? T20 (T20. 1)))
  (is (not (instance? T (T20. 1))))
  (is (not (instance? T20 (T. 1)))))

;; VS-internal: the function every runtime class test reads. The JVM answers of `(.getName (class x))` are the expectations.
(deftest the-class-name-of-answers
  (is (= "cnfl.T" (vs.interop/class-name-of (T. 1))))
  (is (= "cnfl.T20" (vs.interop/class-name-of (T20. 1)))))

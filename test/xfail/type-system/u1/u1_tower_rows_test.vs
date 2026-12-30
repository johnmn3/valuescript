;; vs-test-timeout: 120
;; gaps: TS-U1.4
(ns u1-tower-rows-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §2.4; step 3's loop, run over the corpus
   once unit N moved it off the marker): the rows the corpus census named. Written 2026-12-18, not built, not run.
   - The tower names unit N routes to and the prelude did not hold: the unchecked casts (analyzer.vs
     num-unchecked-name: vs.core/num-ulong num-uint num-ushort num-ubyte num-uchar num-double, and
     unchecked-negate-int's num-uneg-int) and the exact rows (num-exact-name: vs.core/num-addx num-subx num-mulx
     num-negx). Before the rows a call of one was [:any [:no-summary \"vs.core/num-…\"]].
   - A tuple under :Seqable: a vector literal's type is a tuple, and seq, first, rest and next over one read
     [:any [:no-instance :Seqable \"[:tuple …]\"]] where :Counted, :Conj and :Get already had the tuple's row. The
     element is the join of the tuple's members.
   The fixture is a plain user namespace. The spellings are Clojure's; the routed names are read from the source of
   num-unchecked-name and num-exact-name, not from a run."
  (:require [clojure.test :refer [deftest is]]
            [vs.analyzer :as an]))

(def src
  (str "(ns t)\n"
       ;; the unchecked casts
       "(defn ul [x] (unchecked-long x))\n"
       "(defn ui [x] (unchecked-int x))\n"
       "(defn us [x] (unchecked-short x))\n"
       "(defn ub [x] (unchecked-byte x))\n"
       "(defn uc [x] (unchecked-char x))\n"
       "(defn ud [x] (unchecked-double x))\n"
       "(defn uf [x] (unchecked-float x))\n"
       "(defn un [x] (unchecked-negate-int x))\n"
       "(defn use-ul [] (unchecked-long 2.5))\n"
       ;; the exact rows
       "(defn ax [a b] (java.lang.Math/addExact a b))\n"
       "(defn sx [a b] (java.lang.Math/subtractExact a b))\n"
       "(defn mx [a b] (java.lang.Math/multiplyExact a b))\n"
       "(defn nx [a] (java.lang.Math/negateExact a))\n"
       "(defn use-ax [] (java.lang.Math/addExact 1 2))\n"
       ;; a tuple under :Seqable
       "(defn fst [] (first [1 2]))\n"
       "(defn sq [] (seq [1 2.5]))\n"
       "(defn rst [] (rest [1 2]))\n"
       "(defn fe [] (first []))\n"))

(def types (delay (into {} (an/ty-infer-src src))))
(defn- ty [nm] (get @types (str "t/" nm)))

(deftest the-unchecked-casts-are-typed
  (is (= "[:all [t0] [] [:fn [[t0] :long]]]" (ty "ul")))
  (is (= "[:all [t0] [] [:fn [[t0] :long]]]" (ty "ui")))
  (is (= "[:all [t0] [] [:fn [[t0] :long]]]" (ty "us")))
  (is (= "[:all [t0] [] [:fn [[t0] :long]]]" (ty "ub")))
  (is (= "[:all [t0] [] [:fn [[t0] :char]]]" (ty "uc")))
  (is (= "[:all [t0] [] [:fn [[t0] :double]]]" (ty "ud")))
  (is (= "[:all [t0] [] [:fn [[t0] :double]]]" (ty "uf")))      ;; unchecked-float is num-double's row (num-unchecked-name)
  (is (= "[:all [t0] [] [:fn [[t0] :long]]]" (ty "un")))
  (is (= "[:fn [[] :long]]" (ty "use-ul"))))

(deftest the-exact-rows-are-num-adds
  (is (= "[:all [t0 t1 t2] [[:Arith :add t0 t1 t2]] [:fn [[t0 t1] t2]]]" (ty "ax")))
  (is (= "[:all [t0 t1 t2] [[:Arith :sub t0 t1 t2]] [:fn [[t0 t1] t2]]]" (ty "sx")))
  (is (= "[:all [t0 t1 t2] [[:Arith :mul t0 t1 t2]] [:fn [[t0 t1] t2]]]" (ty "mx")))
  (is (= "[:all [t0] [[:Num t0]] [:fn [[t0] t0]]]" (ty "nx")))
  (is (= "[:fn [[] :long]]" (ty "use-ax"))))

(deftest a-tuple-is-seqable
  (is (= "[:fn [[] [:or :long :nil]]]" (ty "fst")))                              ;; first's row: [:or :nil <element>]
  (is (= "[:fn [[] [:or :nil [:seq [:or :double :long]]]]]" (ty "sq")))          ;; the element is the members' join
  (is (= "[:fn [[] [:seq :long]]]" (ty "rst"))))

;; NEGATIVE: no summary of the fixture holds a refusal the rows answer
(deftest no-row-of-these-is-missing
  (is (= 18 (count @types)))
  (is (every? (fn [[_ s]] (nil? (re-find #":no-summary \"vs\.core/num-" s))) @types))
  (is (every? (fn [[_ s]] (nil? (re-find #":no-instance :Seqable" s))) @types))
  (is (every? (fn [[_ s]] (= s (an/ty-canon s))) @types)))

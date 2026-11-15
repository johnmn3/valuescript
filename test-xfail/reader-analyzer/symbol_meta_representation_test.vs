;; gaps: RAM-03 RAM-04 · constraints: L11/C6 L11/C9 L11/C11
(ns smr
  "RAM-03 / RAM-04, C6 + C9 + C11 -- the VS-internal half of the L11 symbol-meta unit:
   what the reader's metadata keying decides about a deftype's REPRESENTATION, which the JVM has no counterpart to (its fields are plain
   JVM fields; a deftype is no map and holds no cell or struct block). The JVM-measured contract they stand for: a field is mutable iff ITS
   OWN type's field vector marks it (JVM, measured: `(deftype M [^:unsynchronized-mutable c]) (deftype N [c])` runs M's `(set! c …)`
   and N as a plain deftype; a deftype whose field is NOT marked refuses `(set! c …)` in a method, `Cannot assign to non-mutable: c` --
   an IllegalArgumentException at compile time), and a layout hint is plain metadata that changes nothing about another type. So N's `c`
   is a plain field and `(deftype A [a]) (deftype B [^:int32 a])` leaves A a map-shaped instance (rt-typed kind 2), never a fixed-layout
   block. The two scenarios use different field names (c, a) so the one leak cannot mask the other.

   MEASURED before the unit (over the member link of the type-object follow-up): N's `c` held in a cell (`prog-h-field-cell?` true; with
   N alone, false), `(set! (.-c (N. 1)) 9)` succeeded instead of refusing, A was a struct block (`rt-typed-kind` 0, not 2) and A's first
   constructor call past 32 bits trapped. Cause: program_runtime.vs `atm`/`symm` keyed a symbol's metadata by its text.

   STATE: the producer is in source (program_runtime.vs `atm`/`symm`/`symmf` key a symbol's metadata by its block's offset, the
   occurrence; port_direct_symbol_meta.py in this directory proves it at the port). BUILDER-BOUND on the next bake (a kernel-module port,
   taken by the chain's cut): FAIL / WALLED on a builder carrying the old table."
  (:require [clojure.test :refer [deftest is]]))

(deftype M [^:mutable c])
(deftype N [c])

(deftest a-mutable-mark-is-its-own-types-field
  (is (true? (vs.core/prog-h-field-cell? (vs.core/prog-h-raw-get (M. 1) :c))))
  (is (false? (vs.core/prog-h-field-cell? (vs.core/prog-h-raw-get (N. 1) :c)))))

(deftest set-bang-of-a-plain-field-refuses-beside-a-mutable-one
  (is (thrown-with-msg? IllegalArgumentException #"immutable field c" (set! (.-c (N. 1)) 9)))
  (let [m (M. 1)] (is (= 9 (set! (.-c m) 9))) (is (= 9 (.-c m)))))

(deftype A [a])
(deftype B [^:int32 a])

(deftest a-layout-hint-is-its-own-types-field
  (is (= 2 (vs.core/rt-typed-kind (A. 1))))
  (is (= "smr.A" (vs.interop/class-name-of (A. 1))))
  (is (= "smr.B" (vs.interop/class-name-of (B. 1))))
  (is (= 4294967297 (.-a (A. 4294967297))))
  (is (= 1 (.-a (B. 4294967297)))))   ;; B keeps its int32 narrowing (C11; VSv1's slot, no JVM counterpart)

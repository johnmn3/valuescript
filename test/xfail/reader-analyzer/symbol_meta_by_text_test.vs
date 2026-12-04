;; gaps: RAM-04 · constraints: L11/C11
(ns smbt
  "RAM-04, C11 -- a layout hint (`^:int32`) belongs to the field it is written on, not
   to every symbol of the file that spells the same name: reader metadata belongs to the symbol OCCURRENCE the reader attached it to,
   as on the JVM. MEASURED before the L11 symbol-meta unit (over the member link of the type-object follow-up, and on the committed
   builder): `(deftype A [a]) (deftype B [^:int32 a])` built A as a fixed-layout block, because the reader attached a symbol's metadata
   through program_runtime.vs `atm`, whose table (`symm`, `symmf`: tbl_get by_bytes = 1, the pairs scanned from the end, last wins) was
   keyed by the symbol's TEXT -- every symbol `a` of the compile took B's `^:int32`, macros.vs -leg-slab? read A's one field as hinted,
   and A--vs-new's int32 narrowing trapped at the first constructor call that holds a value past 32 bits (rc 134,
   `program/prog:vs.core/rt-struct-set-mut`, even for an A built before B's definition: the file is read whole first). The JVM keeps
   the field's own type: `^:int32` is plain metadata there and `(.-a (A. 4294967297))` answers 4294967297 (JVM receipt: the commit
   body of the red commit of the symbol-meta unit; before it, the type-object follow-up's).

   STATE: the producer is in source (the L11 symbol-meta unit: program_runtime.vs `atm`/`symm`/`symmf` key a symbol's metadata by its
   block's offset, the occurrence; port_direct_symbol_meta.py in this directory proves it at the port). BUILDER-BOUND on the next bake:
   program_runtime.vs is a kernel-module port, taken by the chain's cut, so the committed builder, and a member link over it, still run
   the old table and WALL here (run trap `smbt/A--vs-new`); this file moves to vs/test/vs with the landed builder. The sibling files symbol_meta_occurrence_test.vs and symbol_meta_representation_test.vs carry the
   rest of the unit's contract, each type with its own field names so the leaks cannot mask one another (a `^:mutable a` beside this
   file's types would have kept A out of the fixed-layout rule and hidden the defect)."
  (:require [clojure.test :refer [deftest is]]))

(deftype A [a])
(deftype B [^:int32 a])

(deftest a-hint-on-one-types-field-is-that-types
  (is (= 4294967297 (.-a (A. 4294967297))))
  (is (= 1 (.-a (A. 1)))))

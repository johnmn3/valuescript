(ns java.math.BigDecimal
  "java.math.BigDecimal — the JDK method surface over ValueScript's bigdec values (register #45).
   A ValueScript bigdec IS a java.math.BigDecimal (vs.interop/class-name-of); what was missing is this
   file: no java.math class file existed, so vs.interop's find-method* found no :methods for the class
   and every method call threw IllegalArgumentException (a no-arg call read as a missing field). The
   launcher half of the same defect: vs-wasm-leg's java_builtin dropped this class from the live set —
   java.math.BigDecimal was the builtin table's only fully-qualified (unprefixed) row, and the leg's
   extraction only expanded the L./J./U./C./R./I. shorthand (fixed in vs-wasm-leg).

   Shipped here: the comparison + Number face, each defn over clojure.core/compare and the casts,
   which compute correctly in the java-prelude compilation. NOT here, with their blockers named:
   - add / subtract / multiply / divide / negate / abs, and the intValue / longValue casts: the
     java-prelude pair compilation miscompiles clojure.core's arithmetic and the int/long casts
     over bigdec parameters — measured on this branch: a defn (+ this o) over (1M, 2M) returns the
     long 6 (bare and clojure.core-qualified alike), (apply + …) and +' throw ClassCastException,
     (int this) throws ClassCastException; compare and (double this) over the same parameters are
     exact, and the same forms in a user program compute 3M. They land with that substrate fix.
   - scale / unscaledValue / setScale / precision: they read the kernel's bd_scale / bd_u, which no
     prog: export reaches from a class file; they land with the kernel export that exposes them.
   floatValue answers (double this): ValueScript has no Float type (register #44), so the double
   is the closest value the tower holds." {:vs/lang true}
  (:require [vs.interop :as i]))

(defn compareTo [this o] (compare this o))
(defn signum [this] (compare this 0))
(defn min* [this o] (if (<= (compare this o) 0) this o))
(defn max* [this o] (if (>= (compare this o) 0) this o))

(i/register-class! "java.math.BigDecimal"
  {:super "java.lang.Number"
   :interfaces ["java.lang.Comparable"]
   :methods {"compareTo"   (fn [this o] (compareTo this o))
             "signum"      (fn [this] (signum this))
             "min"         (fn [this o] (min* this o))
             "max"         (fn [this o] (max* this o))
             "equals"      (fn [this o] (= this o))
             "toString"    (fn [this] (str this))
             "doubleValue" (fn [this] (double this))
             "floatValue"  (fn [this] (double this))}})

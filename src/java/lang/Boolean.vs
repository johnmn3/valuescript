(ns java.lang.Boolean
  "java.lang.Boolean — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). A ValueScript boolean is a java.lang.Boolean." {:vs/lang true}
  (:require [vs.interop :as i]))

(def TRUE true)
(def FALSE false)
;; Boolean/TYPE: the primitive class (make-array's kind operand; L09 C11)
(def TYPE (i/class-for "boolean"))

(defn parseBoolean
  "Boolean.parseBoolean: true exactly when s is \"true\" ignoring case (nil is false)"
  [s]
  (and (string? s) (= (clojure.string/lower-case s) "true")))

(defn valueOf
  "Boolean.valueOf(String) / (boolean)"
  [x]
  (if (boolean? x) x (parseBoolean x)))

(defn toString [b] (if b "true" "false"))
(defn hashCode [b] (if b 1231 1237))
(defn compare-booleans [a b] (cond (= a b) 0 a 1 :else -1))
(defn compare [a b] (compare-booleans a b))
(defn logicalAnd [a b] (and a b))
(defn logicalOr [a b] (or a b))
(defn logicalXor [a b] (not= a b))

(defn getBoolean
  "Boolean.getBoolean: the system property named `name` is \"true\" (none is set here but the JDK's
   defaults, none of them booleans)"
  [name]
  false)

(i/register-class! "java.lang.Boolean"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable" "java.lang.Comparable"]
   :ctor (fn [x] (if (boolean? x) x (parseBoolean x)))
   :methods {"booleanValue" (fn [this] this)
             "compareTo"    (fn [this o] (compare-booleans this o))
             "equals"       (fn [this o] (and (boolean? o) (= this o)))
             "hashCode"     (fn [this] (hashCode this))
             "toString"     (fn [this] (toString this))}})

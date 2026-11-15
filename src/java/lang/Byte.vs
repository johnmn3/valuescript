(ns java.lang.Byte
  "java.lang.Byte — the JDK surface Clojure programs call (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md). A byte collapses into java.lang.Long; the statics keep the JDK's
   range checks and messages (Byte.parseByte parses an int, then range-checks it, as the JDK's)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Number :as n]
            [java.lang.Integer]))

(def MIN_VALUE -128)
(def MAX_VALUE 127)
(def SIZE 8)
(def BYTES 1)
;; Long/TYPE and its kin: the primitive class (Clojure's `(make-array Long/TYPE 2 3)` reads the name to pick the array's kind; L09 C11)
(def TYPE (i/class-for "byte"))

(defn parseByte
  "Byte.parseByte(s) / (s, radix): an int, then \"Value out of range. Value:\\\"s\\\" Radix:r\" past a byte"
  ([s] (parseByte s 10))
  ([s radix]
   (let [v (java.lang.Integer/parseInt s radix)]
     (if (or (< v MIN_VALUE) (> v MAX_VALUE))
       (n/nfe! (str "Value out of range. Value:\"" s "\" Radix:" radix))
       v))))

(defn valueOf
  ([x] (if (number? x) x (parseByte x)))
  ([s radix] (parseByte s radix)))

(defn decode
  "Byte.decode: Integer.decode, then \"Value v out of range from input nm\" past a byte"
  [nm]
  (let [v (java.lang.Integer/decode nm)]
    (if (or (< v MIN_VALUE) (> v MAX_VALUE))
      (n/nfe! (str "Value " v " out of range from input " nm))
      v)))

(defn toString [x] (n/integral->string (n/number-arg! x) 10))
(defn compare [x y] (- x y))
(defn hashCode [x] x)
(defn toUnsignedInt [x] (if (< x 0) (+ x 256) x))

(i/register-class! "java.lang.Byte"
  {:super "java.lang.Number"
   :interfaces ["java.lang.Comparable"]
   :ctor (fn [x] (if (string? x) (parseByte x) (n/number-arg! x)))})

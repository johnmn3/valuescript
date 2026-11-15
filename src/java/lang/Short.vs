(ns java.lang.Short
  "java.lang.Short — the JDK surface Clojure programs call (UP1 A6a; contract
   test/up1-conformance/A6-CONTRACT.md). A short collapses into java.lang.Long; the statics keep the JDK's
   range checks and messages (Short.parseShort parses an int, then range-checks it, as the JDK's)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Number :as n]
            [java.lang.Integer]))

(def MIN_VALUE -32768)
(def MAX_VALUE 32767)
(def SIZE 16)
(def BYTES 2)
;; Long/TYPE and its kin: the primitive class (Clojure's `(make-array Long/TYPE 2 3)` reads the name to pick the array's kind; L09 C11)
(def TYPE (i/class-for "short"))

(defn parseShort
  "Short.parseShort(s) / (s, radix): an int, then \"Value out of range. Value:\\\"s\\\" Radix:r\" past a short"
  ([s] (parseShort s 10))
  ([s radix]
   (let [v (java.lang.Integer/parseInt s radix)]
     (if (or (< v MIN_VALUE) (> v MAX_VALUE))
       (n/nfe! (str "Value out of range. Value:\"" s "\" Radix:" radix))
       v))))

(defn valueOf
  ([x] (if (number? x) x (parseShort x)))
  ([s radix] (parseShort s radix)))

(defn decode
  "Short.decode: Integer.decode, then \"Value v out of range from input nm\" past a short"
  [nm]
  (let [v (java.lang.Integer/decode nm)]
    (if (or (< v MIN_VALUE) (> v MAX_VALUE))
      (n/nfe! (str "Value " v " out of range from input " nm))
      v)))

(defn toString [x] (n/integral->string (n/number-arg! x) 10))
(defn compare [x y] (- x y))
(defn hashCode [x] x)

(i/register-class! "java.lang.Short"
  {:super "java.lang.Number"
   :interfaces ["java.lang.Comparable"]
   :ctor (fn [x] (if (string? x) (parseShort x) (n/number-arg! x)))})

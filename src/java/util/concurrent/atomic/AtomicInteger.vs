(ns java.util.concurrent.atomic.AtomicInteger
  "java.util.concurrent.atomic.AtomicInteger — the JDK surface (UP1 A6c; A6-CONTRACT.md §4): AtomicLong's methods
   (java.util.concurrent.atomic.AtomicLong/-methods) over an int, every result wrapped to 32 bits as the JDK's int
   arithmetic wraps (Integer/MAX_VALUE + 1 is Integer/MIN_VALUE)." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.util.concurrent.atomic.AtomicLong :as al]))

(defn -wrap32 [x] (let [m (bit-and x 0xffffffff)] (if (>= m 2147483648) (- m 4294967296) m)))

(i/register-class! "java.util.concurrent.atomic.AtomicInteger"
  {:super "java.lang.Number"
   :interfaces ["java.io.Serializable"]
   :ctor (fn ([] (i/new-object "java.util.concurrent.atomic.AtomicInteger" {:value (atom 0)}))
             ([v] (i/new-object "java.util.concurrent.atomic.AtomicInteger" {:value (atom (-wrap32 v))})))
   :methods (al/-methods -wrap32 "applyAsInt" "applyAsInt")})

(ns java.util.Date
  "java.util.Date — the JDK surface Clojure programs call (UP1 A6c; A6-CONTRACT.md §4).

   A Date is the value {:vs-type \"java.util.Date\" :millis <epoch ms>}: two Dates of one instant are equal and hash
   alike, as Date.equals answers. Its deprecated field getters (getYear, getHours, …) and toString read the default
   zone (java.util.TimeZone/getDefault), as the JDK's do.

   Named limit: setTime / setYear / … (a Date is an immutable value here; mutating one in place needs a
   content-equal mutable instance, which `=` cannot see — use a new Date)." {:vs/lang true}
  (:require [vs.interop :as i]
            [System :as arm]
            [java.util.TimeZone :as tz]))

(defn -date
  "the Date of epoch ms t"
  [t]
  (i/new-object "java.util.Date" {:millis t}))

(defn -millis-of
  "the epoch ms of a Date (or of a number, taken as ms)"
  [d]
  (if (number? d) d (get d :millis)))

(defn -local-fields
  "the Date's calendar fields on the default zone's wall clock"
  [d]
  (let [t (get d :millis)]
    (tz/-fields t (tz/-offset-at (tz/getDefault) t))))

(defn -local-millis
  "the epoch ms of a wall-clock reading in the default zone (the deprecated constructors' and UTC's fields:
   year - 1900, month 0-11, lenient overflow)"
  [y m d h mi s]
  (let [yy (+ 1900 y (tz/-floor-div m 12))
        mm (mod m 12)
        local (+ (* (+ (tz/-days-from-civil yy (+ mm 1) 1) (- d 1)) 86400000)
                 (* h 3600000) (* mi 60000) (* s 1000))]
    local))

(defn UTC
  "Date/UTC (deprecated): the epoch ms of year - 1900, month, date, hours, minutes, seconds read as UTC"
  [y m d h mi s]
  (-local-millis y m d h mi s))

(defn -to-string
  "EEE MMM dd HH:mm:ss zzz yyyy on the default zone (Date.toString)"
  [d]
  (let [z   (tz/getDefault)
        t   (get d :millis)
        f   (tz/-fields t (tz/-offset-at z t))
        dst (tz/-in-dst? (tz/-info z) t)]
    (str (str (nth tz/-day-short (- (get f :dow) 1)) " " (nth tz/-month-short (get f :month)) " "
              (tz/-pad (get f :day) 2) " ")
         (str (tz/-pad (get f :hour) 2) ":" (tz/-pad (get f :minute) 2) ":" (tz/-pad (get f :second) 2))
         (str " " (tz/-name z dst 0) " " (get f :year)))))

(defn -compare [a b]
  (let [x (get a :millis) y (-millis-of b)]
    (cond (< x y) -1 (> x y) 1 :else 0)))

(defn -hash
  "Date.hashCode: (int) (t ^ (t >>> 32)) of the epoch ms t"
  [t]
  (let [hi (tz/-floor-div t 4294967296)
        lo (- t (* hi 4294967296))
        hi (mod hi 4294967296)]
    (bit-xor (if (>= lo 2147483648) (- lo 4294967296) lo)
             (if (>= hi 2147483648) (- hi 4294967296) hi))))

(defn -immutable [mname]
  (fn [this & args]
    (i/throw! "java.lang.UnsupportedOperationException"
              (str "Date." mname ": a java.util.Date is an immutable value in ValueScript; build a new Date"))))

(i/register-class! "java.util.Date"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable" "java.lang.Cloneable" "java.lang.Comparable"]
   :ctor (fn
           ([] (-date (arm/currentTimeMillis)))
           ([t] (if (number? t)
                  (-date t)
                  (i/throw! "java.lang.IllegalArgumentException" "Date(String) is not carried: use SimpleDateFormat.parse")))
           ([y m d] (-date (tz/-utc-of-local (tz/getDefault) (-local-millis y m d 0 0 0))))
           ([y m d h mi] (-date (tz/-utc-of-local (tz/getDefault) (-local-millis y m d h mi 0))))
           ([y m d h mi s] (-date (tz/-utc-of-local (tz/getDefault) (-local-millis y m d h mi s)))))
   :methods
   {"getTime"     (fn [this] (get this :millis))
    "before"      (fn [this o] (< (get this :millis) (-millis-of o)))
    "after"       (fn [this o] (> (get this :millis) (-millis-of o)))
    "compareTo"   (fn [this o] (-compare this o))
    "equals"      (fn [this o] (and (map? o) (= (get o :vs-type) "java.util.Date") (= (get this :millis) (get o :millis))))
    "hashCode"    (fn [this] (-hash (get this :millis)))
    "clone"       (fn [this] this)
    "toString"    (fn [this] (-to-string this))
    "getYear"     (fn [this] (- (get (-local-fields this) :year) 1900))
    "getMonth"    (fn [this] (get (-local-fields this) :month))
    "getDate"     (fn [this] (get (-local-fields this) :day))
    "getDay"      (fn [this] (- (get (-local-fields this) :dow) 1))
    "getHours"    (fn [this] (get (-local-fields this) :hour))
    "getMinutes"  (fn [this] (get (-local-fields this) :minute))
    "getSeconds"  (fn [this] (get (-local-fields this) :second))
    "getTimezoneOffset" (fn [this] (- (quot (tz/-offset-at (tz/getDefault) (get this :millis)) 60000)))
    "toGMTString" (fn [this]
                    (let [f (tz/-fields (get this :millis) 0)]
                      (str (get f :day) " " (nth tz/-month-short (get f :month)) " " (get f :year) " "
                           (str (tz/-pad (get f :hour) 2) ":" (tz/-pad (get f :minute) 2) ":" (tz/-pad (get f :second) 2))
                           " GMT")))
    "toInstant"   (fn [this] (i/throw! "java.lang.UnsupportedOperationException" "Date.toInstant (java.time is not carried)"))
    "setTime"     (-immutable "setTime")
    "setYear"     (-immutable "setYear")
    "setMonth"    (-immutable "setMonth")
    "setDate"     (-immutable "setDate")
    "setHours"    (-immutable "setHours")
    "setMinutes"  (-immutable "setMinutes")
    "setSeconds"  (-immutable "setSeconds")}})

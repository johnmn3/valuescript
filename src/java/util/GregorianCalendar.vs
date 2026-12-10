(ns java.util.GregorianCalendar
  "java.util.GregorianCalendar — the JDK surface Clojure programs call (UP1 A6c; A6-CONTRACT.md §4). The calendar
   behind java.util.Calendar/getInstance; java.util.Calendar's own file holds the field constants.

   A calendar is mutable, as the JDK's is: the instance {:vs-type \"java.util.GregorianCalendar\" :state <atom>} holds
   its instant, zone, leniency and week rules in the atom, so (doto (GregorianCalendar.) (.setTimeInMillis t)
   (.setTimeZone z)) changes the one calendar every alias sees. A `set` is deferred as the JDK defers it: the fields
   set since the last computation are resolved together on the next read (the most recently set date field picks the
   combination — DAY_OF_MONTH, DAY_OF_YEAR, WEEK_OF_YEAR, WEEK_OF_MONTH or DAY_OF_WEEK_IN_MONTH with DAY_OF_WEEK —
   and HOUR + AM_PM against HOUR_OF_DAY), leniently unless setLenient false. add / roll follow the JDK's rules
   (a month or year add pins the day of the month; a day add keeps the wall-clock time across a zone change).

   Named limits: the calendar is proleptic Gregorian (no Julian cutover before 1582-10-15); getDisplayName answers
   the English names; toZonedDateTime / toInstant (java.time) are not carried. Two calendars are `=` only when
   they are one calendar (their state is an atom); `.equals` compares content as the JDK does." {:vs/lang true}
  (:require [vs.interop :as i]
            [System :as arm]
            [java.util.TimeZone :as tz]
            [java.util.Date])
  (:refer-clojure :exclude [hash]))

(def -field-names ["ERA" "YEAR" "MONTH" "WEEK_OF_YEAR" "WEEK_OF_MONTH" "DAY_OF_MONTH" "DAY_OF_YEAR" "DAY_OF_WEEK"
                   "DAY_OF_WEEK_IN_MONTH" "AM_PM" "HOUR" "HOUR_OF_DAY" "MINUTE" "SECOND" "MILLISECOND"
                   "ZONE_OFFSET" "DST_OFFSET"])
(def -min-values [0 1 0 1 0 1 1 1 1 0 0 0 0 0 0 -46800000 0])
(def -max-values [1 292278994 11 53 6 31 366 7 6 1 11 23 59 59 999 50400000 7200000])
(def -least-max-values [1 292269054 11 52 4 28 365 7 4 1 11 23 59 59 999 50400000 1200000])

(def BC 0)
(def AD 1)

;; ── weeks (the JDK's getWeekNumber over a first day of the week and a minimal first week) ─────────────────────
(defn -on-or-before
  "the epoch day on or before day d that is weekday dow (1 Sunday … 7 Saturday)"
  [d dow]
  (- d (mod (- (tz/-day-of-week d) dow) 7)))

(defn -first-week-start
  "the epoch day week 1 of the period starting at day1 starts on"
  [fdow mdays day1]
  (let [f (-on-or-before (+ day1 6) fdow)]
    (if (>= (- f day1) mdays) (- f 7) f)))

(defn -week-number [fdow mdays day1 d]
  (+ (tz/-floor-div (- d (-first-week-start fdow mdays day1)) 7) 1))

(defn -week-of-year
  "WEEK_OF_YEAR of epoch day d in (astronomical) year y"
  [fdow mdays y d]
  (let [jan1 (tz/-days-from-civil y 1 1)
        w    (-week-number fdow mdays jan1 d)]
    (cond
      (= w 0) (-week-number fdow mdays (tz/-days-from-civil (- y 1) 1 1) (- jan1 1))
      (>= w 52) (let [njan1 (tz/-days-from-civil (+ y 1) 1 1)
                      nfirst (-on-or-before (+ njan1 6) fdow)]
                  (if (and (>= (- nfirst njan1) mdays) (>= d (- nfirst 7))) 1 w))
      :else w)))

;; ── the fields of an instant ──────────────────────────────────────────────────────────────────────────────────
(defn -all-fields
  "the 17 calendar fields (ERA … DST_OFFSET) of the instant `millis` in zone z under the week rules"
  [millis z fdow mdays]
  (let [off  (tz/-offset-at z millis)
        raw  (get (tz/-info z) :raw)
        f    (tz/-fields millis off)
        y    (get f :year)
        m    (get f :month)
        d    (get f :days)
        dom  (get f :day)
        hour (get f :hour)]
    [(if (> y 0) 1 0) (if (> y 0) y (- 1 y)) m
     (-week-of-year fdow mdays y d) (-week-number fdow mdays (tz/-days-from-civil y (+ m 1) 1) d)
     dom (get f :doy) (get f :dow) (+ (quot (- dom 1) 7) 1)
     (if (< hour 12) 0 1) (mod hour 12) hour (get f :minute) (get f :second) (get f :milli)
     raw (- off raw)]))

(defn -fields-of [st] (-all-fields (get st :millis) (get st :zone) (get st :fdow) (get st :mdays)))

;; ── resolving set fields into an instant ──────────────────────────────────────────────────────────────────────
(defn -resolve-local
  "the wall-clock epoch ms the state's fields read (its instant's fields, overridden by the fields set since)"
  [st]
  (let [base   (-fields-of st)
        sets   (get st :set)
        stamps (get st :stamps)
        fdow   (get st :fdow)
        mdays  (get st :mdays)
        fv     (fn [k] (if (contains? sets k) (get sets k) (nth base k)))
        sp     (fn [k] (get stamps k 0))
        y0     (if (= (fv 0) 0) (- 1 (fv 1)) (fv 1))
        m0     (fv 2)
        y      (+ y0 (tz/-floor-div m0 12))
        m      (mod m0 12)
        month1 (tz/-days-from-civil y (+ m 1) 1)
        dow    (fv 7)
        best   (max (sp 5) (sp 6) (sp 7) (sp 3) (sp 4) (sp 8))
        day    (cond
                 (or (= best 0) (= best (sp 5)))
                   (+ month1 (- (fv 5) 1))
                 (= best (sp 6))
                   (+ (tz/-days-from-civil y 1 1) (- (fv 6) 1))
                 (or (= best (sp 3)) (and (= best (sp 7)) (> (sp 3) (max (sp 4) (sp 8)))))
                   (+ (-first-week-start fdow mdays (tz/-days-from-civil y 1 1)) (* (- (fv 3) 1) 7) (mod (- dow fdow) 7))
                 (or (= best (sp 8)) (and (= best (sp 7)) (> (sp 8) (sp 4))))
                   (let [n (fv 8)]
                     (if (>= n 0)
                       (+ month1 (mod (- dow (tz/-day-of-week month1)) 7) (* (- n 1) 7))
                       (let [last (+ month1 (- (tz/-month-length y (+ m 1)) 1))]
                         (+ (- last (mod (- (tz/-day-of-week last) dow) 7)) (* (+ n 1) 7)))))
                 :else
                   (+ (-first-week-start fdow mdays month1) (* (- (fv 4) 1) 7) (mod (- dow fdow) 7)))
        hod    (if (> (max (sp 10) (sp 9)) (sp 11)) (+ (* 12 (fv 9)) (fv 10)) (fv 11))]
    (+ (* day 86400000) (* hod 3600000) (* (fv 12) 60000) (* (fv 13) 1000) (fv 14))))

(defn -resolve
  "the instant the state's set fields name (an explicit ZONE_OFFSET / DST_OFFSET overrides the zone's)"
  [st]
  (let [local (-resolve-local st)
        sets  (get st :set)]
    (if (or (contains? sets 15) (contains? sets 16))
      (let [base (-fields-of st)]
        (- local (if (contains? sets 15) (get sets 15) (nth base 15)) (if (contains? sets 16) (get sets 16) (nth base 16))))
      (tz/-utc-of-local (get st :zone) local))))

(defn -validate!
  "a non-lenient calendar's check of its set fields: out of range -> the field's name; a value the instant does
   not read back -> NAME: set -> read (IllegalArgumentException, the JDK's messages)"
  [st millis]
  (let [sets (get st :set)]
    (loop [k 0]
      (when (< k 17)
        (if (and (contains? sets k)
                 (or (< (get sets k) (nth -min-values k)) (> (get sets k) (nth -max-values k))))
          (i/throw! "java.lang.IllegalArgumentException" (nth -field-names k))
          (recur (+ k 1)))))
    (let [now (-all-fields millis (get st :zone) (get st :fdow) (get st :mdays))]
      (loop [k 0]
        (when (< k 17)
          (if (and (contains? sets k) (not (= (get sets k) (nth now k))))
            (i/throw! "java.lang.IllegalArgumentException"
                      (str (nth -field-names k) ": " (get sets k) " -> " (nth now k)))
            (recur (+ k 1))))))))

(defn -complete
  "the state with its set fields resolved into its instant (stored back in the atom)"
  [this]
  (let [a  (get this :state)
        st (deref a)]
    (if (empty? (get st :set))
      st
      (let [m (-resolve st)]
        (when (not (get st :lenient)) (-validate! st m))
        (let [st2 (assoc st :millis m :set {} :stamps {})]
          (reset! a st2)
          st2)))))

(defn -check-field [f]
  (when (or (not (integer? f)) (< f 0) (> f 16))
    (i/throw! "java.lang.ArrayIndexOutOfBoundsException" (str "Index " f " out of bounds for length 17"))))

(defn -set!
  "records field f := v, to be resolved on the next read"
  [this f v]
  (-check-field f)
  (swap! (get this :state)
         (fn [st] (assoc st :set (assoc (get st :set) f v)
                            :stamps (assoc (get st :stamps) f (get st :next))
                            :next (+ (get st :next) 1))))
  nil)

(defn -set-millis! [this m]
  (swap! (get this :state) (fn [st] (assoc st :millis m :set {} :stamps {})))
  nil)

(defn -get [this f]
  (-check-field f)
  (nth (-fields-of (-complete this)) f))

(defn -millis [this] (get (-complete this) :millis))

;; ── add and roll ──────────────────────────────────────────────────────────────────────────────────────────────
(defn -pin-day!
  "after a year or month change: the day of the month pinned to the month's length (the JDK's pinDayOfMonth)"
  [this y m dom]
  (let [len (tz/-month-length y (+ m 1))]
    (when (> dom len) (-set! this 5 len))))

(defn -set-year! [this y]
  (if (> y 0)
    (do (-set! this 0 1) (-set! this 1 y))
    (do (-set! this 0 0) (-set! this 1 (- 1 y)))))

(defn -add!
  "Calendar.add — the JDK's GregorianCalendar.add"
  [this f amount]
  (-check-field f)
  (when (not (= amount 0))
    (let [st (-complete this)
          fs (-fields-of st)
          y  (if (= (nth fs 0) 0) (- 1 (nth fs 1)) (nth fs 1))]
      (cond
        (or (= f 15) (= f 16)) (i/throw! "java.lang.IllegalArgumentException" nil)
        (= f 0) (let [era (+ (nth fs 0) amount)] (-set! this 0 (if (> era 1) 1 (if (< era 0) 0 era))))
        (= f 1) (let [ny (if (= (nth fs 0) 1) (+ (nth fs 1) amount) (- 1 (- (nth fs 1) amount)))]
                  (-set-year! this ny)
                  (-pin-day! this ny (nth fs 2) (nth fs 5)))
        (= f 2) (let [mm (+ (nth fs 2) amount)
                      ny (+ y (tz/-floor-div mm 12))
                      nm (mod mm 12)]
                  (when (not (= ny y)) (-set-year! this ny))
                  (-set! this 2 nm)
                  (-pin-day! this ny nm (nth fs 5)))
        (>= f 10) (-set-millis! this (+ (get st :millis)
                                         (* amount (cond (or (= f 10) (= f 11)) 3600000 (= f 12) 60000
                                                         (= f 13) 1000 :else 1))))
        :else
          (let [delta (cond (or (= f 3) (= f 4) (= f 8)) (* amount 7)
                            (= f 9) (quot amount 2)
                            :else amount)
                tod0  (+ (* (+ (nth fs 11) (if (= f 9) (* 12 (rem amount 2)) 0)) 3600000)
                         (* (nth fs 12) 60000) (* (nth fs 13) 1000) (nth fs 14))
                fd0   (tz/-floor-div (+ (get st :millis) (nth fs 15) (nth fs 16)) 86400000)
                fd1   (cond (>= tod0 86400000) (+ fd0 1) (< tod0 0) (- fd0 1) :else fd0)
                tod   (cond (>= tod0 86400000) (- tod0 86400000) (< tod0 0) (+ tod0 86400000) :else tod0)
                fd    (+ fd1 delta)
                zoff  (+ (nth fs 15) (nth fs 16))
                t1    (- (+ (* fd 86400000) tod) zoff)
                zoff2 (tz/-offset-at (get st :zone) t1)
                diff  (- zoff zoff2)]
            (if (= diff 0)
              (-set-millis! this t1)
              (let [t2 (+ t1 diff)]
                (if (= (tz/-floor-div (+ t2 (tz/-offset-at (get st :zone) t2)) 86400000) fd)
                  (-set-millis! this t2)
                  (-set-millis! this t1))))))))
  nil)

(defn -roll!
  "Calendar.roll — the field moved by amount within its range, the larger fields unchanged"
  [this f amount]
  (-check-field f)
  (when (not (= amount 0))
    (let [st (-complete this)
          fs (-fields-of st)
          y  (if (= (nth fs 0) 0) (- 1 (nth fs 1)) (nth fs 1))
          wrap (fn [v lo hi] (+ lo (mod (- (+ v amount) lo) (+ (- hi lo) 1))))]
      (cond
        (or (= f 15) (= f 16)) (i/throw! "java.lang.IllegalArgumentException" nil)
        (or (= f 0) (= f 1)) (-add! this f amount)
        (= f 2) (let [nm (wrap (nth fs 2) 0 11)] (-set! this 2 nm) (-pin-day! this y nm (nth fs 5)))
        (= f 5) (-set! this 5 (wrap (nth fs 5) 1 (tz/-month-length y (+ (nth fs 2) 1))))
        (= f 6) (-set! this 6 (wrap (nth fs 6) 1 (if (tz/-leap-year? y) 366 365)))
        (= f 7) (let [d0 (- (nth fs 7) (get st :fdow))
                      d1 (mod (+ d0 amount) 7)]
                  (-set-millis! this (+ (get st :millis) (* (- d1 (mod d0 7)) 86400000))))
        (= f 9) (-set! this 9 (wrap (nth fs 9) 0 1))
        (= f 10) (-set! this 10 (wrap (nth fs 10) 0 11))
        (= f 11) (-set! this 11 (wrap (nth fs 11) 0 23))
        (= f 12) (-set! this 12 (wrap (nth fs 12) 0 59))
        (= f 13) (-set! this 13 (wrap (nth fs 13) 0 59))
        (= f 14) (-set! this 14 (wrap (nth fs 14) 0 999))
        :else (-add! this f amount))))
  nil)

;; ── construction ──────────────────────────────────────────────────────────────────────────────────────────────
(defn -calendar
  "a new calendar at the instant `millis` in zone z (US week rules: weeks start Sunday, a first week of 1 day)"
  [millis z]
  (i/new-object "java.util.GregorianCalendar"
                {:state (atom {:millis millis :zone z :lenient true :fdow 1 :mdays 1 :set {} :stamps {} :next 1})}))

(defn -at-local
  "a calendar on the default zone at the wall-clock fields (month 0-11): the fields are SET, not yet resolved, as
   the JDK's constructor leaves them (a later setLenient false checks them against what they resolve to)"
  [y m d h mi s]
  (let [z (tz/getDefault)
        c (-calendar (tz/-utc-of-local z 0) z)]
    (-set! c 1 y) (-set! c 2 m) (-set! c 5 d) (-set! c 11 h) (-set! c 12 mi) (-set! c 13 s) (-set! c 14 0)
    c))

(defn -zone? [x] (and (map? x) (= (get x :vs-type) "java.util.TimeZone")))

(defn -display-name
  "the English name of a field's value: MONTH, DAY_OF_WEEK, AM_PM, ERA (style 1 SHORT, 2 LONG); nil for others"
  [this f style]
  (let [v (-get this f) long? (= 2 (mod style 32768))]
    (cond (= f 2) (nth (if long? tz/-month-names tz/-month-short) v)
          (= f 7) (nth (if long? tz/-day-names tz/-day-short) (- v 1))
          (= f 9) (nth ["AM" "PM"] v)
          (= f 0) (nth ["BC" "AD"] v)
          :else nil)))

(defn -to-string [this]
  (let [st (-complete this)
        fs (-fields-of st)]
    (str (str "java.util.GregorianCalendar[time=" (get st :millis) ",areFieldsSet=true,areAllFieldsSet=true,lenient="
              (get st :lenient) ",zone=" (i/invoke (get st :zone) "toString"))
         (str ",firstDayOfWeek=" (get st :fdow) ",minimalDaysInFirstWeek=" (get st :mdays))
         (clojure.string/join "" (map (fn [k] (str "," (nth -field-names k) "=" (nth fs k))) (range 17)))
         "]")))

(defn -equals [this o]
  (and (map? o) (contains? o :state) (i/instance-of? "java.util.Calendar" o)
       (let [a (-complete this) b (-complete o)]
         (and (= (get a :millis) (get b :millis)) (= (get a :lenient) (get b :lenient))
              (= (get a :fdow) (get b :fdow)) (= (get a :mdays) (get b :mdays)) (= (get a :zone) (get b :zone))))))

(i/register-class! "java.util.GregorianCalendar"
  {:super "java.util.Calendar"
   :interfaces []
   :ctor (fn
           ([] (-calendar (arm/currentTimeMillis) (tz/getDefault)))
           ([z] (-calendar (arm/currentTimeMillis) (if (-zone? z) z (tz/getDefault))))
           ([z locale] (-calendar (arm/currentTimeMillis) z))
           ([y m d] (-at-local y m d 0 0 0))
           ([y m d h mi] (-at-local y m d h mi 0))
           ([y m d h mi s] (-at-local y m d h mi s)))
   :methods
   {"get"              (fn [this f] (-get this f))
    "set"              (fn
                         ([this f v] (-set! this f v))
                         ([this y m d] (-set! this 1 y) (-set! this 2 m) (-set! this 5 d))
                         ([this y m d h mi] (-set! this 1 y) (-set! this 2 m) (-set! this 5 d) (-set! this 11 h) (-set! this 12 mi))
                         ([this y m d h mi s] (-set! this 1 y) (-set! this 2 m) (-set! this 5 d) (-set! this 11 h)
                                              (-set! this 12 mi) (-set! this 13 s)))
    "add"              (fn [this f amount] (-add! this f amount))
    "roll"             (fn [this f amount]
                         (-roll! this f (cond (= amount true) 1 (= amount false) -1 :else amount)))
    "clear"            (fn
                         ([this] (let [z (get (deref (get this :state)) :zone)]
                                   (-set-millis! this (tz/-utc-of-local z 0))))
                         ([this f] (-set! this f (if (= f 5) 1 (if (= f 1) 1970 (nth -min-values f))))))
    "isSet"            (fn [this f] (-check-field f) true)
    "getTime"          (fn [this] (java.util.Date/-date (-millis this)))
    "setTime"          (fn [this d] (-set-millis! this (i/invoke d "getTime")))
    "getTimeInMillis"  (fn [this] (-millis this))
    "setTimeInMillis"  (fn [this m] (-set-millis! this m))
    "getTimeZone"      (fn [this] (get (deref (get this :state)) :zone))
    "setTimeZone"      (fn [this z]
                         (let [a (get this :state) st (deref a)]
                           (if (empty? (get st :set))
                             (reset! a (assoc st :zone z))
                             (reset! a (assoc st :zone z :set {} :stamps {}
                                              :millis (tz/-utc-of-local z (-resolve-local st)))))
                           nil))
    "isLenient"        (fn [this] (get (deref (get this :state)) :lenient))
    "setLenient"       (fn [this b] (swap! (get this :state) (fn [st] (assoc st :lenient (boolean b)))) nil)
    "getFirstDayOfWeek" (fn [this] (get (deref (get this :state)) :fdow))
    "setFirstDayOfWeek" (fn [this d] (-complete this) (swap! (get this :state) (fn [st] (assoc st :fdow d))) nil)
    "getMinimalDaysInFirstWeek" (fn [this] (get (deref (get this :state)) :mdays))
    "setMinimalDaysInFirstWeek" (fn [this d] (-complete this) (swap! (get this :state) (fn [st] (assoc st :mdays d))) nil)
    "getMinimum"       (fn [this f] (-check-field f) (nth -min-values f))
    "getMaximum"       (fn [this f] (-check-field f) (nth -max-values f))
    "getGreatestMinimum" (fn [this f] (-check-field f) (nth -min-values f))
    "getLeastMaximum"  (fn [this f] (-check-field f) (nth -least-max-values f))
    "getActualMinimum" (fn [this f] (-check-field f) (nth -min-values f))
    "getActualMaximum" (fn [this f]
                         (-check-field f)
                         (let [fs (-fields-of (-complete this))
                               y  (if (= (nth fs 0) 0) (- 1 (nth fs 1)) (nth fs 1))
                               st (deref (get this :state))]
                           (cond (= f 5) (tz/-month-length y (+ (nth fs 2) 1))
                                 (= f 6) (if (tz/-leap-year? y) 366 365)
                                 (= f 3) (let [dec31 (tz/-days-from-civil y 12 31)
                                               w (-week-of-year (get st :fdow) (get st :mdays) y dec31)]
                                           (if (= w 1) (-week-of-year (get st :fdow) (get st :mdays) y (- dec31 7)) w))
                                 (= f 4) (-week-number (get st :fdow) (get st :mdays) (tz/-days-from-civil y (+ (nth fs 2) 1) 1)
                                                       (tz/-days-from-civil y (+ (nth fs 2) 1) (tz/-month-length y (+ (nth fs 2) 1))))
                                 (= f 8) (+ (quot (- (tz/-month-length y (+ (nth fs 2) 1)) 1) 7) 1)
                                 :else (nth -max-values f))))
    "isLeapYear"       (fn [this y] (tz/-leap-year? y))
    "getWeekYear"      (fn [this]
                         (let [fs (-fields-of (-complete this))
                               y  (if (= (nth fs 0) 0) (- 1 (nth fs 1)) (nth fs 1))]
                           (cond (and (= (nth fs 3) 1) (= (nth fs 2) 11)) (+ y 1)
                                 (and (>= (nth fs 3) 52) (= (nth fs 2) 0)) (- y 1)
                                 :else y)))
    "isWeekDateSupported" (fn [this] true)
    "getCalendarType"  (fn [this] "gregory")
    "getDisplayName"   (fn [this f style locale] (-display-name this f style))
    "getGregorianChange" (fn [this] (java.util.Date/-date -12219292800000))
    "before"           (fn [this o] (< (-millis this) (i/invoke o "getTimeInMillis")))
    "after"            (fn [this o] (> (-millis this) (i/invoke o "getTimeInMillis")))
    "compareTo"        (fn [this o] (let [a (-millis this) b (i/invoke o "getTimeInMillis")]
                                      (cond (< a b) -1 (> a b) 1 :else 0)))
    "equals"           (fn [this o] (-equals this o))
    "hashCode"         (fn [this] (let [st (-complete this)] (hash [(get st :millis) (get st :zone)])))
    "clone"            (fn [this] (i/new-object "java.util.GregorianCalendar" {:state (atom (-complete this))}))
    "toString"         (fn [this] (-to-string this))
    "toInstant"        (fn [this] (i/throw! "java.lang.UnsupportedOperationException" "Calendar.toInstant (java.time is not carried)"))
    "toZonedDateTime"  (fn [this] (i/throw! "java.lang.UnsupportedOperationException" "GregorianCalendar.toZonedDateTime (java.time is not carried)"))}})

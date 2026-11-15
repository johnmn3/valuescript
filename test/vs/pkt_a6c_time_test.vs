(ns pkt-a6c-time-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]
            [java.util.TimeZone]
            [java.util.Date]
            [java.util.Calendar]
            [java.util.GregorianCalendar]
            [java.text.SimpleDateFormat]))

;; UP1 A6c — the date classes (java.util.TimeZone, Date, Calendar, GregorianCalendar, java.text.SimpleDateFormat)
;; under A6-CONTRACT.md. Spelled through the vs.interop runtime (construct / invoke) and the fully-qualified statics,
;; which is what A6d's lowering turns (java.util.Date. t) and (.getTime d) into. The expected values are the JDK's:
;; the four `time / default zone` corpus rows (c6319 c6320 c6321 c6332) verbatim, and the calendar fields of the
;; `format / %t date-time` rows' instant (1234567890123 = 2009-02-13T23:31:30.123Z).

(defn inv
  "(.m o args…) through vs.interop with fixed arities (never (apply i/invoke …): A6d measured a variadic arity
   mis-dispatched when called as a value)"
  ([o m] (i/invoke o m))
  ([o m a] (i/invoke o m a))
  ([o m a b] (i/invoke o m a b))
  ([o m a b c] (i/invoke o m a b c))
  ([o m a b c d] (i/invoke o m a b c d)))
(defn zone [id] (java.util.TimeZone/getTimeZone id))
(defn cal-at [t id] (doto (i/construct "java.util.GregorianCalendar") (inv "setTimeInMillis" t) (inv "setTimeZone" (zone id))))

(deftest time-zones
  (testing "c6332: zones of one id are equal and hash alike"
    (let [a (zone "America/New_York") b (zone "America/New_York") c (zone "UTC")]
      (inv a "getOffset" 0)
      (is (= [true true true false true true false]
             [(= a b) (= (hash a) (hash b)) (inv a "equals" b) (inv a "equals" c) (contains? #{a} b)
              (= (inv a "hashCode") (inv b "hashCode")) (= a c)]))))
  (testing "offsets follow the zone's daylight rule (US: 2009-03-08 07:00Z .. 2009-11-01 06:00Z)"
    (let [ny (zone "America/New_York")]
      (is (= [-18000000 -18000000 -14400000 -14400000 -18000000]
             (mapv (fn [t] (inv ny "getOffset" t)) [0 1236495599999 1236495600000 1257055199999 1257055200000])))
      (is (= -18000000 (inv ny "getRawOffset")))
      (is (= 3600000 (inv ny "getDSTSavings")))))
  (testing "ids: custom GMT offsets normalized, unknown ids are GMT"
    (is (= "GMT+09:00" (inv (zone "GMT+9") "getID")))
    (is (= -19800000 (inv (zone "GMT-05:30") "getRawOffset")))
    (is (= "GMT" (inv (zone "Nowhere/Else") "getID")))
    (is (= 32400000 (inv (zone "Asia/Tokyo") "getOffset" 1234567890123))))
  (testing "names"
    (is (= "Eastern Standard Time" (inv (zone "America/New_York") "getDisplayName")))
    (is (= "EDT" (inv (zone "America/New_York") "getDisplayName" true 0)))
    (is (= "JST" (inv (zone "Asia/Tokyo") "getDisplayName" false 0)))))

(deftest dates
  (let [d (i/construct "java.util.Date" 1234567890123)]
    (is (= 1234567890123 (inv d "getTime")))
    (is (= d (i/construct "java.util.Date" 1234567890123)))
    (is (= 1912276436 (inv d "hashCode")))
    (is (= true (inv d "before" (i/construct "java.util.Date" 1234567890124))))
    (is (= 1 (inv d "compareTo" (i/construct "java.util.Date" 0))))
    (is (= "java.util.Date" (i/class-name-of d)))
    (testing "the deprecated getters and toString read the default zone (UTC here)"
      (is (= "UTC" (inv (java.util.TimeZone/getDefault) "getID")))
      (is (= [109 1 13 5 23 31 30 0]
             [(inv d "getYear") (inv d "getMonth") (inv d "getDate") (inv d "getDay") (inv d "getHours")
              (inv d "getMinutes") (inv d "getSeconds") (inv d "getTimezoneOffset")]))
      (is (= "Fri Feb 13 23:31:30 UTC 2009" (inv d "toString")))
      (is (= "13 Feb 2009 23:31:30 GMT" (inv d "toGMTString"))))))

(deftest calendars
  (testing "the fields of the %t rows' calendar (ERA … DST_OFFSET), on UTC and on Asia/Tokyo"
    (is (= [1 2009 1 7 2 13 44 6 2 1 11 23 31 30 123 0 0]
           (mapv (fn [f] (inv (cal-at 1234567890123 "UTC") "get" f)) (range 17))))
    (is (= [1 2009 1 7 2 14 45 7 2 0 8 8 31 30 123 32400000 0]
           (mapv (fn [f] (inv (cal-at 1234567890123 "Asia/Tokyo") "get" f)) (range 17)))))
  (testing "a calendar is one mutable object: doto's calls all reach it"
    (let [c (cal-at 1234567890123 "UTC")]
      (is (= 1234567890123 (inv c "getTimeInMillis")))
      (is (= (i/construct "java.util.Date" 1234567890123) (inv c "getTime")))
      (is (= "UTC" (inv (inv c "getTimeZone") "getID")))
      (is (= true (inv c "equals" (inv c "clone"))))))
  (testing "set is deferred: Jan 31, set FEBRUARY then 1 -> Feb 1; set FEBRUARY alone -> Mar 3 (lenient)"
    (let [c (i/construct "java.util.GregorianCalendar" 2009 0 31)]
      (inv c "set" java.util.Calendar/MONTH java.util.Calendar/FEBRUARY)
      (inv c "set" java.util.Calendar/DAY_OF_MONTH 1)
      (is (= [1 1 1233446400000] [(inv c "get" 2) (inv c "get" 5) (inv c "getTimeInMillis")])))
    (let [c (i/construct "java.util.GregorianCalendar" 2009 0 31)]
      (inv c "set" 2 1)
      (is (= [2 3] [(inv c "get" 2) (inv c "get" 5)]))))
  (testing "add pins the day of the month; roll keeps the larger fields"
    (let [c (i/construct "java.util.GregorianCalendar" 2009 0 31 10 30)]
      (inv c "add" java.util.Calendar/MONTH 1)
      (is (= [2009 1 28 10 30] (mapv (fn [f] (inv c "get" f)) [1 2 5 11 12])))
      (inv c "add" java.util.Calendar/DAY_OF_MONTH 30)
      (is (= [2 30] [(inv c "get" 2) (inv c "get" 5)]))
      (inv c "roll" java.util.Calendar/MONTH 11)
      (is (= [2009 1 28] (mapv (fn [f] (inv c "get" f)) [1 2 5])))))
  (testing "a non-lenient calendar refuses a field it cannot read back, with the JDK's message"
    (let [c (i/construct "java.util.GregorianCalendar" 2009 1 1)]
      (inv c "setLenient" false)
      (inv c "set" 5 30)
      (is (= "MONTH: 1 -> 2" (try (inv c "get" 5) (catch :default e (ex-message e)))))))
  (testing "weeks: 2008-12-31 is week 1 of week-year 2009 (US rules)"
    (let [c (i/construct "java.util.GregorianCalendar" 2008 11 31)]
      (is (= [1 2009 5 5] [(inv c "get" 3) (inv c "getWeekYear") (inv c "get" 4) (inv c "get" 8)]))))
  (testing "Calendar/getInstance is a GregorianCalendar on the default zone"
    (let [c (java.util.Calendar/getInstance)]
      (is (= "java.util.GregorianCalendar" (i/class-name-of c)))
      (is (= true (i/instance-of? "java.util.Calendar" c)))
      (is (= "UTC" (inv (inv c "getTimeZone") "getID"))))))

(deftest simple-date-format
  (testing "c6319: setTimeZone is honored, names and offsets included"
    (is (= ["2014-02-28 19:00 EST -0500" "2014-03-01 00:00 GMT +0000" "2014-03-01 09:00 JST +0900"]
           (let [d (i/construct "java.util.Date" 1393632000000)
                 f (fn [z] (let [f (i/construct "java.text.SimpleDateFormat" "yyyy-MM-dd HH:mm zzz Z")]
                             (inv f "setTimeZone" (zone z))
                             (inv f "format" d)))]
             [(f "America/New_York") (f "GMT") (f "Asia/Tokyo")]))))
  (testing "c6320: parse reads in the zone it was given"
    (is (= [1393650000000 1393632000000]
           (let [p (fn [z] (let [f (i/construct "java.text.SimpleDateFormat" "yyyy-MM-dd HH:mm")]
                             (inv f "setTimeZone" (zone z))
                             (inv (inv f "parse" "2014-03-01 00:00") "getTime")))]
             [(p "America/New_York") (p "UTC")]))))
  (testing "c6321: the default zone is one zone everywhere"
    (is (= [true true true]
           (let [d (i/construct "java.util.Date" 1393632000000)
                 dflt (java.util.TimeZone/getDefault)
                 f (i/construct "java.text.SimpleDateFormat" "yyyy-MM-dd HH:mm")
                 g (doto (i/construct "java.text.SimpleDateFormat" "yyyy-MM-dd HH:mm") (inv "setTimeZone" dflt))
                 c (doto (java.util.Calendar/getInstance) (inv "setTime" d))]
             [(= (inv f "format" d) (inv g "format" d))
              (= (inv (inv c "getTimeZone") "getID") (inv dflt "getID"))
              (= (inv d "getHours") (inv c "get" java.util.Calendar/HOUR_OF_DAY))]))))
  (testing "every pattern letter"
    (let [f (i/construct "java.text.SimpleDateFormat"
                         "EEEE, MMMM d, yyyy h:mm:ss.SSS a z (zzzz) XXX X D w W F u k K G yy")]
      (inv f "setTimeZone" (zone "America/New_York"))
      (is (= "Monday, June 30, 2014 8:00:00.123 PM EDT (Eastern Daylight Time) -04:00 -04 181 27 5 5 1 20 8 AD 14"
             (inv f "format" (i/construct "java.util.Date" 1404172800123))))))
  (testing "parse: offsets, abutting fields, ISO 8601, zone names"
    (is (= 1234564290000 (inv (inv (i/construct "java.text.SimpleDateFormat" "dd MMM yy HH:mm:ss Z")
                                   "parse" "13 Feb 09 23:31:30 +0100") "getTime")))
    (is (= 1234567890000 (inv (inv (i/construct "java.text.SimpleDateFormat" "yyyyMMddHHmmss")
                                   "parse" "20090213233130") "getTime")))
    (is (= 1234535490123 (inv (inv (i/construct "java.text.SimpleDateFormat" "yyyy-MM-dd'T'HH:mm:ss.SSSXXX")
                                   "parse" "2009-02-13T23:31:30.123+09:00") "getTime")))
    (is (= 1404187200000 (inv (inv (i/construct "java.text.SimpleDateFormat" "yyyy-MM-dd HH:mm z")
                                   "parse" "2014-07-01 00:00 EDT") "getTime"))))
  (testing "refusals: ParseException with its offset; a bad pattern is IllegalArgumentException"
    (is (= ["java.text.ParseException" "Unparseable date: \"2009-02-13 23:31\"" 10]
           (try (inv (i/construct "java.text.SimpleDateFormat" "yyyy-MM-dd'T'HH:mm") "parse" "2009-02-13 23:31")
                (catch :default e [(i/class-name-of e) (ex-message e) (inv e "getErrorOffset")]))))
    (is (= "Illegal pattern character 'q'"
           (try (i/construct "java.text.SimpleDateFormat" "yyyy-qq") (catch :default e (ex-message e)))))
    (let [f (i/construct "java.text.SimpleDateFormat" "MM/dd/yyyy")]
      (inv f "setLenient" false)
      (is (= "Unparseable date: \"02/30/2009\""
             (try (inv f "parse" "02/30/2009") (catch :default e (ex-message e))))))))

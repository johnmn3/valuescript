(ns java.util.Calendar
  "java.util.Calendar — the JDK surface Clojure programs call (UP1 A6c; A6-CONTRACT.md §4): the field and value
   constants (Calendar/HOUR_OF_DAY, Calendar/JANUARY, …) and Calendar/getInstance, which answers a
   java.util.GregorianCalendar (whose file carries every instance method; Calendar is its abstract superclass)." {:vs/lang true}
  (:require [vs.interop :as i]
            [System :as arm]
            [java.util.TimeZone :as tz]
            [java.util.GregorianCalendar :as gc]))

(def ERA 0)
(def YEAR 1)
(def MONTH 2)
(def WEEK_OF_YEAR 3)
(def WEEK_OF_MONTH 4)
(def DATE 5)
(def DAY_OF_MONTH 5)
(def DAY_OF_YEAR 6)
(def DAY_OF_WEEK 7)
(def DAY_OF_WEEK_IN_MONTH 8)
(def AM_PM 9)
(def HOUR 10)
(def HOUR_OF_DAY 11)
(def MINUTE 12)
(def SECOND 13)
(def MILLISECOND 14)
(def ZONE_OFFSET 15)
(def DST_OFFSET 16)
(def FIELD_COUNT 17)

(def SUNDAY 1)
(def MONDAY 2)
(def TUESDAY 3)
(def WEDNESDAY 4)
(def THURSDAY 5)
(def FRIDAY 6)
(def SATURDAY 7)

(def JANUARY 0)
(def FEBRUARY 1)
(def MARCH 2)
(def APRIL 3)
(def MAY 4)
(def JUNE 5)
(def JULY 6)
(def AUGUST 7)
(def SEPTEMBER 8)
(def OCTOBER 9)
(def NOVEMBER 10)
(def DECEMBER 11)
(def UNDECIMBER 12)

(def AM 0)
(def PM 1)

(def ALL_STYLES 0)
(def SHORT 1)
(def LONG 2)
(def NARROW_FORMAT 4)
(def NARROW_STANDALONE 32772)
(def SHORT_FORMAT 1)
(def LONG_FORMAT 2)
(def SHORT_STANDALONE 32769)
(def LONG_STANDALONE 32770)

(defn getInstance
  "Calendar/getInstance: a GregorianCalendar at the current instant — on the default zone, or the zone given
   (a Locale argument picks no zone)"
  ([] (gc/-calendar (arm/currentTimeMillis) (tz/getDefault)))
  ([z] (gc/-calendar (arm/currentTimeMillis) (if (gc/-zone? z) z (tz/getDefault))))
  ([z locale] (gc/-calendar (arm/currentTimeMillis) z)))

(defn getAvailableCalendarTypes
  "Calendar/getAvailableCalendarTypes — the one calendar carried"
  []
  #{"gregory"})

(i/register-class! "java.util.Calendar"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable" "java.lang.Cloneable" "java.lang.Comparable"]})

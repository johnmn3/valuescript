(ns java.util.TimeZone
  "java.util.TimeZone — the JDK surface Clojure programs call (UP1 A6c; the clinj model, A6-CONTRACT.md §4).

   A zone is the value {:vs-type \"java.util.TimeZone\" :id \"<id>\"}: two zones of one id are equal and hash alike
   (TimeZone/getTimeZone answers a fresh ZoneInfo whose equals compares id and rules). The zone table below carries
   each id's raw offset, its daylight rule and its names; a GMT custom id (GMT+9, GMT-05:30, GMT+0530) is parsed as
   the JDK parses it. An unknown id is GMT, as the JDK answers.

   This file is also the base layer of the date classes (java.util.Date, java.util.GregorianCalendar,
   java.util.Calendar, java.text.SimpleDateFormat): the civil-calendar arithmetic (epoch days <-> year/month/day,
   the day of the week) and the English month and day names live here once, so every date class shares them.

   Not modeled (named limits): a zone's history before its rule's first year (America/New_York before 1967 is
   standard time all year; the EU rule starts 1981; Europe/London's 1968-71 standard +1 is not carried); the
   Julian calendar before the Gregorian cutover of 1582 (dates there are proleptic Gregorian); setID / setRawOffset
   (a zone is an immutable value here)." {:vs/lang true}
  (:require [vs.interop :as i]
            [System :as arm]))

(def SHORT 0)
(def LONG 1)

;; ── civil-calendar arithmetic (proleptic Gregorian; H. Hinnant's days_from_civil / civil_from_days) ─────────────
(defn -floor-div
  "Math.floorDiv over whole numbers"
  [a b]
  (let [q (quot a b)]
    (if (and (not (= (* q b) a)) (not (= (neg? a) (neg? b)))) (- q 1) q)))

(defn -days-from-civil
  "the epoch day (1970-01-01 = 0) of year y, month m (1-12), day d"
  [y m d]
  (let [y   (if (<= m 2) (- y 1) y)
        era (-floor-div y 400)
        yoe (- y (* era 400))
        mp  (if (> m 2) (- m 3) (+ m 9))
        doy (+ (quot (+ (* 153 mp) 2) 5) (- d 1))
        doe (+ (* yoe 365) (quot yoe 4) (- (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

(defn -civil-from-days
  "[year month(1-12) day] of epoch day z"
  [z]
  (let [z   (+ z 719468)
        era (-floor-div z 146097)
        doe (- z (* era 146097))
        yoe (quot (+ (- doe (quot doe 1460)) (quot doe 36524) (- (quot doe 146096))) 365)
        y   (+ yoe (* era 400))
        doy (- doe (+ (* 365 yoe) (quot yoe 4) (- (quot yoe 100))))
        mp  (quot (+ (* 5 doy) 2) 153)
        d   (+ (- doy (quot (+ (* 153 mp) 2) 5)) 1)
        m   (if (< mp 10) (+ mp 3) (- mp 9))]
    [(if (<= m 2) (+ y 1) y) m d]))

(defn -leap-year? [y]
  (and (= 0 (mod y 4)) (or (not (= 0 (mod y 100))) (= 0 (mod y 400)))))

(defn -month-length
  "the days in month m (1-12) of year y"
  [y m]
  (cond (= m 2) (if (-leap-year? y) 29 28)
        (or (= m 4) (= m 6) (= m 9) (= m 11)) 30
        :else 31))

(defn -day-of-week
  "Calendar's DAY_OF_WEEK of epoch day z: 1 Sunday … 7 Saturday (1970-01-01 was a Thursday)"
  [z]
  (+ (mod (+ z 4) 7) 1))

(def -month-names ["January" "February" "March" "April" "May" "June" "July" "August" "September" "October"
                   "November" "December"])
(def -month-short ["Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"])
(def -day-names ["Sunday" "Monday" "Tuesday" "Wednesday" "Thursday" "Friday" "Saturday"])
(def -day-short ["Sun" "Mon" "Tue" "Wed" "Thu" "Fri" "Sat"])

(defn -pad
  "n's decimal digits left-padded with zeros to at least w (a negative n keeps its sign in front)"
  [n w]
  (let [s (str (if (neg? n) (- n) n))
        z (loop [z s] (if (< (count z) w) (recur (str "0" z)) z))]
    (if (neg? n) (str "-" z) z)))

;; ── the zone table ────────────────────────────────────────────────────────────────────────────────────────────
;; id -> {:raw ms :dst ms :rule :us|:eu|:au|nil :names [short-std short-dst long-std long-dst]}
(def -hour 3600000)

(def -zones
  {"UTC"                 {:raw 0 :dst 0 :rule nil :names ["UTC" "UTC" "Coordinated Universal Time" "Coordinated Universal Time"]}
   "GMT"                 {:raw 0 :dst 0 :rule nil :names ["GMT" "GMT" "Greenwich Mean Time" "Greenwich Mean Time"]}
   "America/New_York"    {:raw (* -5 -hour) :dst -hour :rule :us
                          :names ["EST" "EDT" "Eastern Standard Time" "Eastern Daylight Time"]}
   "America/Chicago"     {:raw (* -6 -hour) :dst -hour :rule :us
                          :names ["CST" "CDT" "Central Standard Time" "Central Daylight Time"]}
   "America/Denver"      {:raw (* -7 -hour) :dst -hour :rule :us
                          :names ["MST" "MDT" "Mountain Standard Time" "Mountain Daylight Time"]}
   "America/Phoenix"     {:raw (* -7 -hour) :dst 0 :rule nil
                          :names ["MST" "MST" "Mountain Standard Time" "Mountain Standard Time"]}
   "America/Los_Angeles" {:raw (* -8 -hour) :dst -hour :rule :us
                          :names ["PST" "PDT" "Pacific Standard Time" "Pacific Daylight Time"]}
   "Europe/London"       {:raw 0 :dst -hour :rule :eu
                          :names ["GMT" "BST" "Greenwich Mean Time" "British Summer Time"]}
   "Europe/Paris"        {:raw -hour :dst -hour :rule :eu
                          :names ["CET" "CEST" "Central European Standard Time" "Central European Summer Time"]}
   "Europe/Berlin"       {:raw -hour :dst -hour :rule :eu
                          :names ["CET" "CEST" "Central European Standard Time" "Central European Summer Time"]}
   "Asia/Tokyo"          {:raw (* 9 -hour) :dst 0 :rule nil
                          :names ["JST" "JST" "Japan Standard Time" "Japan Standard Time"]}
   "Asia/Shanghai"       {:raw (* 8 -hour) :dst 0 :rule nil
                          :names ["CST" "CST" "China Standard Time" "China Standard Time"]}
   "Asia/Kolkata"        {:raw (+ (* 5 -hour) 1800000) :dst 0 :rule nil
                          :names ["IST" "IST" "India Standard Time" "India Standard Time"]}
   "Australia/Sydney"    {:raw (* 10 -hour) :dst -hour :rule :au
                          :names ["AEST" "AEDT" "Australian Eastern Standard Time" "Australian Eastern Daylight Time"]}})

;; the JDK's other spellings of the table's zones (ZoneInfoFile's aliases and old three-letter ids)
(def -aliases
  {"Etc/UTC" "UTC" "Etc/GMT" "GMT" "Etc/Greenwich" "GMT" "Greenwich" "GMT" "Etc/UCT" "UTC" "UCT" "UTC"
   "Universal" "UTC" "Zulu" "UTC" "Etc/Universal" "UTC" "Etc/Zulu" "UTC" "GMT0" "GMT" "Etc/GMT0" "GMT"
   "US/Eastern" "America/New_York" "US/Central" "America/Chicago" "US/Mountain" "America/Denver"
   "US/Arizona" "America/Phoenix" "US/Pacific" "America/Los_Angeles" "GB" "Europe/London" "Japan" "Asia/Tokyo"
   "PRC" "Asia/Shanghai" "Asia/Calcutta" "Asia/Kolkata" "Australia/NSW" "Australia/Sydney"
   "PST" "America/Los_Angeles" "CST" "America/Chicago" "JST" "Asia/Tokyo" "IST" "Asia/Kolkata"
   "ECT" "Europe/Paris" "CTT" "Asia/Shanghai" "AET" "Australia/Sydney"})

;; the old fixed ids the JDK keeps as their own zones (no daylight rule)
(def -fixed
  {"EST" {:raw (* -5 -hour) :dst 0 :rule nil :names ["EST" "EST" "Eastern Standard Time" "Eastern Standard Time"]}
   "MST" {:raw (* -7 -hour) :dst 0 :rule nil :names ["MST" "MST" "Mountain Standard Time" "Mountain Standard Time"]}
   "HST" {:raw (* -10 -hour) :dst 0 :rule nil :names ["HST" "HST" "Hawaii Standard Time" "Hawaii Standard Time"]}})

(defn -digits?
  "is s a non-empty run of ASCII digits"
  [s]
  (and (> (count s) 0)
       (loop [k 0]
         (cond (>= k (count s)) true
               (let [c (int (nth s k))] (and (>= c 48) (<= c 57))) (recur (+ k 1))
               :else false))))

(defn -custom-offset
  "the offset in ms of a custom id GMT[+-]h, GMT[+-]hh, GMT[+-]hhmm, GMT[+-]h:mm, GMT[+-]hh:mm (the JDK's
   parseCustomTimeZone), or nil when id is none of them"
  [id]
  (if (and (> (count id) 4) (= "GMT" (subs id 0 3)) (or (= "+" (subs id 3 4)) (= "-" (subs id 3 4))))
    (let [sign (if (= "-" (subs id 3 4)) -1 1)
          body (subs id 4)
          c    (clojure.string/index-of body ":")
          hm   (cond
                 (not (nil? c))
                   (let [h (subs body 0 c) m (subs body (+ c 1))]
                     (if (and (-digits? h) (<= (count h) 2) (-digits? m) (= (count m) 2))
                       [(parse-long h) (parse-long m)] nil))
                 (and (-digits? body) (<= (count body) 2)) [(parse-long body) 0]
                 (and (-digits? body) (= (count body) 4)) [(parse-long (subs body 0 2)) (parse-long (subs body 2))]
                 :else nil)]
      (if (and (not (nil? hm)) (<= (first hm) 23) (<= (second hm) 59))
        (* sign (+ (* (first hm) -hour) (* (second hm) 60000)))
        nil))
    nil))

(defn -offset-id
  "the JDK's normalized custom id of an offset: GMT+09:00, GMT-05:30"
  [off]
  (let [a (if (neg? off) (- off) off)
        h (quot a -hour)
        m (quot (mod a -hour) 60000)]
    (str "GMT" (if (neg? off) "-" "+") (-pad h 2) ":" (-pad m 2))))

(defn -info
  "the table entry of a zone value (or id): its raw offset, daylight savings, rule and names"
  [z]
  (let [id (if (string? z) z (get z :id))]
    (or (get -zones id)
        (get -fixed id)
        (let [off (-custom-offset id)]
          (if (nil? off)
            (get -zones "GMT")
            {:raw off :dst 0 :rule nil :names [id id id id]})))))

;; ── daylight rules ────────────────────────────────────────────────────────────────────────────────────────────
(defn -nth-sunday
  "the epoch day of the n-th Sunday of month m (1-12) of year y"
  [y m n]
  (let [d1 (-days-from-civil y m 1)
        first-sun (+ d1 (mod (- 8 (-day-of-week d1)) 7))]
    (+ first-sun (* 7 (- n 1)))))

(defn -last-sunday
  "the epoch day of the last Sunday of month m (1-12) of year y"
  [y m]
  (let [dl (-days-from-civil y m (-month-length y m))]
    (- dl (- (-day-of-week dl) 1))))

(defn -us-window
  "[start-day end-day] of the US daylight rule in year y (each at 2:00 wall clock), or nil before 1967"
  [y]
  (cond (>= y 2007) [(-nth-sunday y 3 2) (-nth-sunday y 11 1)]
        (>= y 1987) [(-nth-sunday y 4 1) (-last-sunday y 10)]
        (>= y 1976) [(-last-sunday y 4) (-last-sunday y 10)]
        (= y 1975)  [(-days-from-civil 1975 2 23) (-last-sunday y 10)]
        (= y 1974)  [(-days-from-civil 1974 1 6) (-last-sunday y 10)]
        (>= y 1967) [(-last-sunday y 4) (-last-sunday y 10)]
        :else nil))

(defn -in-dst?
  "is the instant t (epoch ms) in daylight time under zone entry info"
  [info t]
  (let [rule (get info :rule)
        raw  (get info :raw)
        dst  (get info :dst)
        y    (first (-civil-from-days (-floor-div (+ t raw) 86400000)))]
    (cond
      (nil? rule) false
      (= rule :us)
        (let [w (-us-window y)]
          (if (nil? w)
            false
            (let [start (- (+ (* (first w) 86400000) (* 2 -hour)) raw)
                  end   (- (+ (* (second w) 86400000) (* 2 -hour)) raw dst)]
              (and (>= t start) (< t end)))))
      (= rule :eu)
        (if (< y 1981)
          false
          (let [start (+ (* (-last-sunday y 3) 86400000) -hour)
                end   (+ (* (-last-sunday y (if (< y 1996) 9 10)) 86400000) -hour)]
            (and (>= t start) (< t end))))
      (= rule :au)
        (let [start (- (+ (* (if (>= y 2008) (-nth-sunday y 10 1) (-last-sunday y 10)) 86400000) (* 2 -hour)) raw)
              end   (- (+ (* (if (>= y 2008) (-nth-sunday y 4 1) (-last-sunday y 3)) 86400000) (* 3 -hour)) raw dst)]
          (or (< t end) (>= t start)))
      :else false)))

(defn -offset-at
  "the zone's total offset (raw + daylight) at the instant t, in ms"
  [z t]
  (let [info (-info z)]
    (if (-in-dst? info t) (+ (get info :raw) (get info :dst)) (get info :raw))))

(defn -utc-of-local
  "the instant whose wall clock in zone z reads `local` (epoch ms of the wall fields as if UTC): the daylight
   reading when it is one, else the standard one — a skipped wall time (the spring gap) reads forward, as the
   JDK's lenient calendar does"
  [z local]
  (let [info (-info z)
        u-std (- local (get info :raw))
        u-dst (- u-std (get info :dst))]
    (if (and (> (get info :dst) 0) (-in-dst? info u-dst)) u-dst u-std)))

(defn -fields
  "the calendar fields of the instant t on the wall clock at offset off (ms):
   {:year :month (0-11) :day :hour :minute :second :milli :dow (1 Sunday) :doy (1-366) :days (local epoch day)}"
  [t off]
  (let [local (+ t off)
        days  (-floor-div local 86400000)
        ms    (- local (* days 86400000))
        ymd   (-civil-from-days days)
        y     (nth ymd 0)]
    {:year y :month (- (nth ymd 1) 1) :day (nth ymd 2)
     :hour (quot ms -hour) :minute (quot (mod ms -hour) 60000) :second (quot (mod ms 60000) 1000)
     :milli (mod ms 1000) :dow (-day-of-week days) :doy (+ (- days (-days-from-civil y 1 1)) 1) :days days}))

(defn -offset-text
  "an offset in ms as RFC 822 text: +0900, -0500 (SimpleDateFormat's Z, format's %tz)"
  [off]
  (let [a (if (neg? off) (- off) off)]
    (str (if (neg? off) "-" "+") (-pad (quot a -hour) 2) (-pad (quot (mod a -hour) 60000) 2))))

(defn -name
  "the zone's display name: daylight? picks the daylight name, style SHORT (0) or LONG (1)"
  [z daylight? style]
  (let [info  (-info z)
        names (get info :names)
        dl    (and daylight? (> (get info :dst) 0))]
    (nth names (+ (if (= style 0) 0 2) (if dl 1 0)))))

;; ── the zone values ───────────────────────────────────────────────────────────────────────────────────────────
(defn -zone [id] (i/new-object "java.util.TimeZone" {:id id}))

(defn getTimeZone
  "TimeZone/getTimeZone: the zone of a known id or alias, a GMT custom id normalized (GMT+9 -> GMT+09:00), else GMT"
  [id]
  (cond
    (and (map? id) (= (get id :vs-type) "java.util.TimeZone")) id
    (not (string? id)) (i/throw! "java.lang.NullPointerException" nil)
    (contains? -zones id) (-zone id)
    (contains? -fixed id) (-zone id)
    (contains? -aliases id) (-zone id)
    :else (let [off (-custom-offset id)]
            (cond (nil? off) (-zone "GMT")
                  :else (-zone (-offset-id off))))))

(defn -env-default
  "the default zone's id: the TZ environment variable when it names a zone this table knows, else UTC"
  []
  (let [tz (arm/getenv "TZ")]
    (if (and (string? tz) (or (contains? -zones tz) (contains? -aliases tz))) tz "UTC")))

(def -default (atom nil))

(defn getDefault
  "TimeZone/getDefault — the program's default zone (TimeZone/setDefault's, else the TZ environment's, else UTC)"
  []
  (let [d (deref -default)]
    (if (nil? d)
      (let [z (-zone (-env-default))] (reset! -default z) z)
      d)))

(defn setDefault
  "TimeZone/setDefault — nil restores the environment's default"
  [z]
  (reset! -default z)
  nil)

(defn getAvailableIDs
  "TimeZone/getAvailableIDs: the ids this table carries (sorted), or those of one raw offset"
  ([] (vec (sort (concat (keys -zones) (keys -fixed) (keys -aliases)))))
  ([raw] (vec (filter (fn [id] (= raw (get (-info id) :raw))) (getAvailableIDs)))))

(i/register-class! "java.util.TimeZone"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable" "java.lang.Cloneable"]
   :methods
   {"getID"               (fn [this] (get this :id))
    "getRawOffset"        (fn [this] (get (-info this) :raw))
    "getDSTSavings"       (fn [this] (get (-info this) :dst))
    "useDaylightTime"     (fn [this] (not (nil? (get (-info this) :rule))))
    "observesDaylightTime" (fn [this] (not (nil? (get (-info this) :rule))))
    "getOffset"           (fn
                            ([this t] (-offset-at this t))
                            ([this era y m d dow ms]
                             (let [local (+ (* (-days-from-civil (if (= era 0) (- 1 y) y) (+ m 1) d) 86400000) ms)]
                               (-offset-at this (- local (get (-info this) :raw))))))
    "inDaylightTime"      (fn [this date] (-in-dst? (-info this) (i/invoke date "getTime")))
    "hasSameRules"        (fn [this other]
                            (and (not (nil? other))
                                 (let [a (-info this) b (-info other)]
                                   (and (= (get a :raw) (get b :raw)) (= (get a :dst) (get b :dst))
                                        (= (get a :rule) (get b :rule))))))
    "getDisplayName"      (fn
                            ([this] (-name this false 1))
                            ([this locale] (-name this false 1))
                            ([this daylight? style] (-name this daylight? style))
                            ([this daylight? style locale] (-name this daylight? style)))
    "toZoneId"            (fn [this] (i/throw! "java.lang.UnsupportedOperationException" "TimeZone.toZoneId (java.time is not carried)"))
    "clone"               (fn [this] this)
    "equals"              (fn [this o] (= this o))
    "hashCode"            (fn [this] (hash (get this :id)))
    "toString"            (fn [this]
                            (let [info (-info this)]
                              (str (str "sun.util.calendar.ZoneInfo[id=\"" (get this :id) "\",offset=" (get info :raw))
                                   (str ",dstSavings=" (get info :dst) ",useDaylight=" (not (nil? (get info :rule))) "]"))))}})

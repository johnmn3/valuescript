(ns js.Date
  "js.Date — JavaScript's Date (CLJSJ; docs/cljs-compat/design.md §5). A Date is a box holding its time value (epoch
   milliseconds). The program has no time zone (WASI gives none), so local time IS UTC: getHours answers getUTCHours,
   getTimezoneOffset 0 (recorded). Calendar fields come from Howard Hinnant's days <-> civil algorithms, in .vs. A
   time value is a long (TimeClip truncates it) or NaN, so every field is computed over longs."
  (:require [vs.cljs :as j]))

(defn- arg [args k] (nth args k nil))
(defn- fdiv
  "floor division of two longs"
  [a b]
  (let [q (quot a b)] (if (and (not (zero? (rem a b))) (not= (neg? a) (neg? b))) (dec q) q)))

(defn- finite? [x] (not (or (j/nan? x) (= x j/infinity) (= x (- 0 j/infinity)))))

(defn time-clip
  "JavaScript's TimeClip: NaN for a time value that is not finite or lies past 8.64e15 ms of the epoch, else the value
   truncated to a long"
  [t]
  (if (or (not (finite? t)) (> (if (< t 0) (- 0 t) t) 8.64e15)) j/nan-value (long t)))

(defn days->civil
  "[year month(1-12) day] of the day number z (days since 1970-01-01)"
  [z]
  (let [z (+ z 719468)
        era (fdiv z 146097)
        doe (- z (* era 146097))
        yoe (quot (- doe (quot doe 1460) (- 0 (quot doe 36524)) (quot doe 146096)) 365)
        y (+ yoe (* era 400))
        doy (- doe (- (+ (* 365 yoe) (quot yoe 4)) (quot yoe 100)))
        mp (quot (+ (* 5 doy) 2) 153)
        d (+ (- doy (quot (+ (* 153 mp) 2) 5)) 1)
        m (if (< mp 10) (+ mp 3) (- mp 9))]
    [(if (<= m 2) (+ y 1) y) m d]))

(defn civil->days
  "the day number of year y, month m (1-12, may overflow), day d"
  [y m d]
  (let [y (+ y (fdiv (- m 1) 12)) m (+ 1 (- (- m 1) (* 12 (fdiv (- m 1) 12))))
        y (if (<= m 2) (- y 1) y)
        era (fdiv y 400)
        yoe (- y (* era 400))
        mp (if (> m 2) (- m 3) (+ m 9))
        doy (+ (quot (+ (* 153 mp) 2) 5) (- d 1))
        doe (+ (* yoe 365) (quot yoe 4) (- 0 (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

(defn utc
  "Date.UTC: the time value of the fields (month 0-based, as JavaScript's), each truncated to an integer; NaN when one
   is not finite or lies past 9e15. The day number is computed over longs, the time value summed in doubles as
   JavaScript's MakeDate does, then TimeClip."
  [y mo d h mi s ms]
  (let [fs [y mo d h mi s ms]]
    (if (every? (fn [x] (and (finite? x) (<= (if (< x 0) (- 0 x) x) 9.0e15))) fs)
      (let [[y mo d h mi s ms] (map long fs)]
        (time-clip (+ (* 86400000.0 (civil->days y (+ mo 1) d)) (* 3600000.0 h) (* 60000.0 mi) (* 1000.0 s) (double ms))))
      j/nan-value)))

(defn fields
  "[year month(0-11) day hours minutes seconds ms weekday(0 Sunday)] of time value t"
  [t]
  (let [days (fdiv t 86400000)
        ms-of-day (- t (* days 86400000))
        c (days->civil days)
        wd (let [w (rem (+ 4 days) 7)] (if (< w 0) (+ w 7) w))]
    [(nth c 0) (dec (nth c 1)) (nth c 2) (quot ms-of-day 3600000) (rem (quot ms-of-day 60000) 60)
     (rem (quot ms-of-day 1000) 60) (rem ms-of-day 1000) wd]))

(defn- pad [n w] (let [s (str n)] (str (apply str (repeat (- w (count s)) "0")) s)))

(defn iso-string [t]
  (let [f (fields t) y (nth f 0)]
    (str (if (or (< y 0) (> y 9999)) (str (if (< y 0) "-" "+") (pad (if (< y 0) (- 0 y) y) 6)) (pad y 4))
         "-" (pad (inc (nth f 1)) 2) "-" (pad (nth f 2) 2) "T" (pad (nth f 3) 2) ":" (pad (nth f 4) 2) ":"
         (pad (nth f 5) 2) "." (pad (nth f 6) 3) "Z")))

(defn- digits [s a b] (let [v (j/parse-int (subs s a b) 10)] (if (j/nan? v) nil v)))

(defn parse-iso
  "Date.parse of ISO-8601 text: YYYY, YYYY-MM, YYYY-MM-DD, then THH:MM[:SS[.sss]] and Z or ±HH:MM; NaN otherwise"
  [s]
  (let [s (j/to-str s) n (count s)
        y (if (>= n 4) (digits s 0 4) nil)
        mo (if (and (>= n 7) (= (subs s 4 5) "-")) (digits s 5 7) 1)
        d (if (and (>= n 10) (= (subs s 7 8) "-")) (digits s 8 10) 1)
        t? (and (> n 10) (or (= (subs s 10 11) "T") (= (subs s 10 11) " ")))
        h (if t? (digits s 11 13) 0)
        mi (if t? (digits s 14 16) 0)
        sec (if (and t? (> n 16) (= (subs s 16 17) ":")) (digits s 17 19) 0)
        msp (if (and t? (> n 19) (= (subs s 19 20) ".")) (let [e (loop [k 20] (if (and (< k n) (let [c (int (nth s k))] (and (>= c 48) (<= c 57)))) (recur (inc k)) k))]
                                                          [(digits (str (subs s 20 e) "000") 0 3) e])
                [0 (if (and t? (> n 16) (= (subs s 16 17) ":")) 19 (if t? 16 n))])
        rest-s (subs s (min n (nth msp 1)))
        off (cond (or (= rest-s "") (= rest-s "Z")) 0
                  (and (= (count rest-s) 6) (or (= (subs rest-s 0 1) "+") (= (subs rest-s 0 1) "-")))
                  (let [sg (if (= (subs rest-s 0 1) "-") -1 1)] (* sg (+ (* 60 (digits rest-s 1 3)) (digits rest-s 4 6))))
                  :else nil)]
    (if (or (nil? y) (nil? mo) (nil? d) (nil? h) (nil? mi) (nil? sec) (nil? (nth msp 0)) (nil? off))
      j/nan-value
      (time-clip (- (utc y (dec mo) d h mi sec (nth msp 0)) (* off 60000))))))

(defn- t-of [dt] (j/get-prop dt "-time"))
(defn make [t] (j/make-box "js.Date" [["-time" (time-clip t)]]))

(defn- field [k] (fn [dt] (let [t (t-of dt)] (if (j/nan? t) t (nth (fields t) k)))))

(def proto-methods
  {"getTime" (fn [dt] (t-of dt)) "valueOf" (fn [dt] (t-of dt))
   "getFullYear" (field 0) "getMonth" (field 1) "getDate" (field 2) "getHours" (field 3) "getMinutes" (field 4)
   "getSeconds" (field 5) "getMilliseconds" (field 6) "getDay" (field 7)
   "getUTCFullYear" (field 0) "getUTCMonth" (field 1) "getUTCDate" (field 2) "getUTCHours" (field 3)
   "getUTCMinutes" (field 4) "getUTCSeconds" (field 5) "getUTCMilliseconds" (field 6) "getUTCDay" (field 7)
   "getTimezoneOffset" (fn [dt] 0)
   "setTime" (fn [dt t] (j/set-prop! dt "-time" (time-clip (j/to-number t))))
   "toISOString" (fn [dt] (let [t (t-of dt)] (if (j/nan? t) (j/throw-range-error! "Invalid time value") (iso-string t))))
   "toJSON" (fn [dt & _] (let [t (t-of dt)] (if (j/nan? t) nil (iso-string t))))
   "toString" (fn [dt] (let [t (t-of dt)] (if (j/nan? t) "Invalid Date" (iso-string t))))
   "toUTCString" (fn [dt] (iso-string (t-of dt)))
   "toDateString" (fn [dt] (subs (iso-string (t-of dt)) 0 10))
   "toLocaleDateString" (fn [dt & _] (subs (iso-string (t-of dt)) 0 10))
   "toLocaleTimeString" (fn [dt & _] (subs (iso-string (t-of dt)) 11 19))
   "toLocaleString" (fn [dt & _] (let [s (iso-string (t-of dt))] (str (subs s 0 10) " " (subs s 11 19))))})

(j/register-class! "js.Date" {:super "js.Object" :methods proto-methods})

(defn- construct-date [args]
  (let [n (count args)]
    (cond (= n 0) (make (j/now-ms))
          (= n 1) (let [x (arg args 0)]
                    (make (cond (number? x) x
                                (and (map? x) (= (get x :vs-type) "js.Date")) (t-of x)
                                :else (parse-iso x))))
          :else (let [v (fn [k dflt] (let [x (arg args k)] (if (nil? x) dflt (j/to-number x))))]
                  (make (utc (v 0 1970) (v 1 0) (v 2 1) (v 3 0) (v 4 0) (v 5 0) (v 6 0)))))))

(def ctor
  (j/register-global! "Date"
    (j/make-ctor "js.Date"
                 (fn [& a] (construct-date a))
                 (fn [& _] (iso-string (j/now-ms)))
                 [["now" (fn [& _] (j/now-ms))]
                  ["parse" (fn [& a] (parse-iso (arg a 0)))]
                  ["UTC" (fn [& a] (let [v (fn [k dflt] (let [x (arg a k)] (if (nil? x) dflt (j/to-number x))))]
                                     (utc (v 0 1970) (v 1 0) (v 2 1) (v 3 0) (v 4 0) (v 5 0) (v 6 0))))]])))

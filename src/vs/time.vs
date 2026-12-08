(ns vs.time
  "vs.time — instants as epoch milliseconds (UTC), with no host call but the clock: the shape the broker's auth and
   provisioning code names (`(t/to-epoch-seconds (t/now))`, `(t/format (t/now) \"YYYYMMDDTHHmmssZ\")` — atom.broker
   atom-broker/services/atom-broker/src/broker/auth/{jwt,refresh}.vs, provision/bucket.vs).

   An instant is what this leg's dates already are (vs.net.s3-sign: `(js/Date. …)` answers epoch millis): a number of
   milliseconds since 1970-01-01T00:00:00Z. Every function that takes one also takes an inst (`#inst`,
   `(java.util.Date. ms)`: its inst-ms) and ISO-8601 UTC text (\"YYYY-MM-DD\", \"YYYY-MM-DDTHH:MM:SS[.sss]Z\").

     (now)                     the clock: System/currentTimeMillis
     (to-epoch-millis t)       t's milliseconds
     (to-epoch-seconds t)      t's whole seconds (floored)
     (from-epoch-seconds s)    the instant s seconds after the epoch
     (plus-seconds t s)        t moved by s seconds
     (parse-iso s)             ISO-8601 UTC text -> the instant
     (to-iso t)                \"YYYY-MM-DDTHH:MM:SS.sssZ\"
     (format t pattern)        the pattern with YYYY (or yyyy) MM DD (or dd) HH mm ss SSS replaced by t's UTC fields,
                               zero-padded; every other character is itself (\"YYYYMMDDTHHmmssZ\" is SigV4's amz-date)

   The civil date is Hinnant's civil-from-days / days-from-civil over the proleptic Gregorian calendar, floored, so an
   instant before 1970 formats as its own date (vs.core's prog-h-inst-text runs the same arithmetic for #inst)."
  {:vs/lang true}
  (:refer-clojure :exclude [format]))

(def ^:private MS-DAY 86400000)

(defn- -floor-div [a b] (quot (- a (mod a b)) b))

(defn- -digit [s i] (let [c (- (.charCodeAt s i) 48)] (if (and (>= c 0) (<= c 9)) c (throw (ex-info (str "vs.time/parse-iso: not ISO-8601 UTC text: " s) {:text s})))))
(defn- -digits [s i n]
  (loop [k i acc 0]
    (if (< k (+ i n)) (recur (inc k) (+ (* acc 10) (-digit s k))) acc)))

(defn- -days-from-civil [y m d]
  (let [y   (if (<= m 2) (- y 1) y)
        era (-floor-div y 400)
        yoe (- y (* era 400))
        doy (+ (quot (+ (* 153 (if (> m 2) (- m 3) (+ m 9))) 2) 5) (- d 1))
        doe (+ (* yoe 365) (quot yoe 4) (- (quot yoe 100)) doy)]
    (+ (* era 146097) doe -719468)))

;; [y m d] of the day number dn (days after 1970-01-01)
(defn- -civil-from-days [dn]
  (let [z   (+ dn 719468)
        era (-floor-div z 146097)
        doe (- z (* era 146097))
        yoe (quot (+ (- doe (quot doe 1460)) (quot doe 36524) (- (quot doe 146096))) 365)
        doy (- doe (+ (* 365 yoe) (quot yoe 4) (- (quot yoe 100))))
        mp  (quot (+ (* 5 doy) 2) 153)
        d   (+ (- doy (quot (+ (* 153 mp) 2) 5)) 1)
        m   (if (< mp 10) (+ mp 3) (- mp 9))
        y   (+ yoe (* era 400) (if (<= m 2) 1 0))]
    [y m d]))

(defn parse-iso
  "ISO-8601 UTC text (\"YYYY-MM-DD\", \"YYYY-MM-DDTHH:MM[:SS[.sss]]Z\") -> epoch millis"
  [s]
  (let [n (count s)]
    (when (< n 10) (throw (ex-info (str "vs.time/parse-iso: not ISO-8601 UTC text: " s) {:text s})))
    (+ (* MS-DAY (-days-from-civil (-digits s 0 4) (-digits s 5 2) (-digits s 8 2)))
       (if (>= n 16) (+ (* 3600000 (-digits s 11 2)) (* 60000 (-digits s 14 2))) 0)
       (if (and (>= n 19) (= ":" (subs s 16 17))) (* 1000 (-digits s 17 2)) 0)
       (if (and (>= n 23) (= "." (subs s 19 20))) (-digits s 20 3) 0))))

(defn to-epoch-millis "t's milliseconds: t epoch millis, an inst, or ISO-8601 UTC text" [t]
  (cond (number? t) (long t)
        (string? t) (parse-iso t)
        (inst? t)   (inst-ms t)
        :else (throw (ex-info (str "vs.time: not an instant: " (pr-str t)) {:value t}))))

(defn now "the clock, epoch millis" [] (System/currentTimeMillis))
(defn to-epoch-seconds "t's whole seconds since the epoch (floored)" [t] (-floor-div (to-epoch-millis t) 1000))
(defn from-epoch-seconds "the instant s seconds after the epoch, epoch millis" [s] (* (long s) 1000))
(defn plus-seconds "t moved by s seconds, epoch millis" [t s] (+ (to-epoch-millis t) (* (long s) 1000)))

(defn- -pad [n w]
  (loop [s (str n)] (if (< (count s) w) (recur (str "0" s)) s)))

;; the UTC fields of t: [y mo d h mi s ms]
(defn- -fields [t]
  (let [ms  (to-epoch-millis t)
        tod (mod ms MS-DAY)
        [y mo d] (-civil-from-days (-floor-div ms MS-DAY))]
    [y mo d (quot tod 3600000) (quot (mod tod 3600000) 60000) (quot (mod tod 60000) 1000) (mod tod 1000)]))

(def ^:private TOKENS
  ;; longest first; [token field-index width]
  [["YYYY" 0 4] ["yyyy" 0 4] ["SSS" 6 3] ["MM" 1 2] ["DD" 2 2] ["dd" 2 2] ["HH" 3 2] ["mm" 4 2] ["ss" 5 2]])

(defn- -token-at [p i]
  (loop [k 0]
    (when (< k (count TOKENS))
      (let [tok (nth TOKENS k) w (count (nth tok 0))]
        (if (and (<= (+ i w) (count p)) (= (nth tok 0) (subs p i (+ i w))))
          tok
          (recur (inc k)))))))

(defn format
  "the pattern with YYYY / yyyy, MM, DD / dd, HH, mm, ss and SSS replaced by t's UTC fields, zero-padded; every
   other character is itself"
  [t pattern]
  (let [f (-fields t) n (count pattern)]
    (loop [i 0 out []]
      (if (< i n)
        (let [tok (-token-at pattern i)]
          (if tok
            (recur (+ i (count (nth tok 0))) (conj out (-pad (nth f (nth tok 1)) (nth tok 2))))
            (recur (inc i) (conj out (subs pattern i (inc i))))))
        (apply str out)))))

(defn to-iso "\"YYYY-MM-DDTHH:MM:SS.sssZ\"" [t] (format t "YYYY-MM-DDTHH:mm:ss.SSSZ"))

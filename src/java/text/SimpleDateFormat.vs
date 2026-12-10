(ns java.text.SimpleDateFormat
  "java.text.SimpleDateFormat — the JDK surface Clojure programs call (UP1 A6c; A6-CONTRACT.md §4).

   A formatter is mutable (setTimeZone, applyPattern, setLenient): {:vs-type \"java.text.SimpleDateFormat\"
   :state <atom {:pattern :tokens :zone :lenient :century}>}. format renders a Date (or a Number of epoch ms) on the
   formatter's zone with the pattern letters G y Y M L w W D d F E u a H k K h m s S z Z X and quoted text, in the
   English (Locale/US) symbols; parse reads text by the same pattern as the JDK's parse does — numeric fields take
   every digit (or exactly the letter count when the next field abuts), names match case-insensitively (the longest
   one), a two-digit yy year falls in the 100 years from 80 years ago, z Z X read a zone name or an offset — then
   resolves the fields on a cleared calendar (java.util.GregorianCalendar's resolution), leniently unless
   setLenient false. Unparsable text throws java.text.ParseException \"Unparseable date: \\\"…\\\"\".

   Named limits: the symbols are English only (a Locale argument is accepted and ignored); getCalendar answers a new
   calendar on the formatter's zone (mutating it does not reach the formatter)." {:vs/lang true}
  (:require [vs.interop :as i]
            [System :as arm]
            [clojure.string :as cs]
            [java.util.TimeZone :as tz]
            [java.util.Date]
            [java.util.GregorianCalendar :as gc]
            [java.text.ParseException])
  (:refer-clojure :exclude [hash]))

;; ── the pattern ───────────────────────────────────────────────────────────────────────────────────────────────
(def -letters "GyMdkHmsSEDFwWahKzZYuXL")

(defn -ch [s k] (subs s k (+ k 1)))

(defn -letter? [c]
  (let [k (int (first c))] (or (and (>= k 65) (<= k 90)) (and (>= k 97) (<= k 122)))))

(defn -quoted
  "the quoted text of p starting after the quote at k (a doubled quote inside is one quote): [text next-index]"
  [p k]
  (loop [j (+ k 1) acc ""]
    (cond (>= j (count p)) (i/throw! "java.lang.IllegalArgumentException" "Unterminated quote")
          (= (-ch p j) "'") (if (and (< (+ j 1) (count p)) (= (-ch p (+ j 1)) "'"))
                              (recur (+ j 2) (str acc "'"))
                              [acc (+ j 1)])
          :else (recur (+ j 1) (str acc (-ch p j))))))

(defn -compile
  "the pattern's tokens: [:lit text] and [:field letter count]; an unknown letter or an unterminated quote is the
   JDK's IllegalArgumentException"
  [p]
  (when (not (string? p)) (i/throw! "java.lang.NullPointerException" nil))
  (loop [k 0 out [] lit ""]
    (if (>= k (count p))
      (if (= lit "") out (conj out [:lit lit]))
      (let [c (-ch p k)]
        (cond
          (= c "'")
            (if (and (< (+ k 1) (count p)) (= (-ch p (+ k 1)) "'"))
              (recur (+ k 2) out (str lit "'"))
              (let [q (-quoted p k)] (recur (second q) out (str lit (first q)))))
          (-letter? c)
            (if (nil? (cs/index-of -letters c))
              (i/throw! "java.lang.IllegalArgumentException" (str "Illegal pattern character '" c "'"))
              (let [e (loop [j (+ k 1)] (if (and (< j (count p)) (= (-ch p j) c)) (recur (+ j 1)) j))
                    n (- e k)]
                (when (and (= c "X") (> n 3))
                  (i/throw! "java.lang.IllegalArgumentException" (str "invalid ISO 8601 format: length=" n)))
                (recur e (conj (if (= lit "") out (conj out [:lit lit])) [:field c n]) "")))
          :else (recur (+ k 1) out (str lit c)))))))

;; ── format ────────────────────────────────────────────────────────────────────────────────────────────────────
(defn -iso-offset [off n]
  (if (= off 0)
    "Z"
    (let [a (if (neg? off) (- off) off)
          h (tz/-pad (quot a 3600000) 2)
          m (tz/-pad (quot (mod a 3600000) 60000) 2)]
      (str (if (neg? off) "-" "+") h (cond (= n 1) "" (= n 2) m :else (str ":" m))))))

(defn -week-year [fs]
  (let [y (if (= (nth fs 0) 0) (- 1 (nth fs 1)) (nth fs 1))]
    (cond (and (= (nth fs 3) 1) (= (nth fs 2) 11)) (+ y 1)
          (and (>= (nth fs 3) 52) (= (nth fs 2) 0)) (- y 1)
          :else y)))

(defn -field-text
  "one pattern letter c repeated n times, rendered from the 17 calendar fields fs on zone z"
  [c n fs z]
  (cond
    (= c "G") (if (= (nth fs 0) 1) "AD" "BC")
    (= c "y") (let [y (nth fs 1)] (if (= n 2) (tz/-pad (mod y 100) 2) (tz/-pad y n)))
    (= c "Y") (let [y (-week-year fs)] (if (= n 2) (tz/-pad (mod y 100) 2) (tz/-pad y n)))
    (or (= c "M") (= c "L")) (let [m (nth fs 2)]
                               (cond (>= n 4) (nth tz/-month-names m)
                                     (= n 3) (nth tz/-month-short m)
                                     :else (tz/-pad (+ m 1) n)))
    (= c "d") (tz/-pad (nth fs 5) n)
    (= c "D") (tz/-pad (nth fs 6) n)
    (= c "F") (tz/-pad (nth fs 8) n)
    (= c "w") (tz/-pad (nth fs 3) n)
    (= c "W") (tz/-pad (nth fs 4) n)
    (= c "E") (nth (if (>= n 4) tz/-day-names tz/-day-short) (- (nth fs 7) 1))
    (= c "u") (tz/-pad (let [d (- (nth fs 7) 1)] (if (= d 0) 7 d)) n)
    (= c "a") (if (= (nth fs 9) 0) "AM" "PM")
    (= c "H") (tz/-pad (nth fs 11) n)
    (= c "k") (tz/-pad (if (= (nth fs 11) 0) 24 (nth fs 11)) n)
    (= c "K") (tz/-pad (nth fs 10) n)
    (= c "h") (tz/-pad (if (= (nth fs 10) 0) 12 (nth fs 10)) n)
    (= c "m") (tz/-pad (nth fs 12) n)
    (= c "s") (tz/-pad (nth fs 13) n)
    (= c "S") (tz/-pad (nth fs 14) n)
    (= c "z") (tz/-name z (not (= (nth fs 16) 0)) (if (>= n 4) 1 0))
    (= c "Z") (tz/-offset-text (+ (nth fs 15) (nth fs 16)))
    (= c "X") (-iso-offset (+ (nth fs 15) (nth fs 16)) n)
    :else ""))

(defn -format-millis [st t]
  (let [z  (get st :zone)
        fs (gc/-all-fields t z 1 1)]
    (cs/join "" (map (fn [tok] (if (= (first tok) :lit) (second tok) (-field-text (nth tok 1) (nth tok 2) fs z)))
                     (get st :tokens)))))

(defn -format [this x]
  (let [st (deref (get this :state))]
    (cond
      (and (map? x) (= (get x :vs-type) "java.util.Date")) (-format-millis st (get x :millis))
      (number? x) (-format-millis st x)
      (and (map? x) (i/instance-of? "java.util.Date" x)) (-format-millis st (i/invoke x "getTime"))
      :else (i/throw! "java.lang.IllegalArgumentException" "Cannot format given Object as a Date"))))

;; ── parse ─────────────────────────────────────────────────────────────────────────────────────────────────────
(defn -digit-at? [s k]
  (and (< k (count s)) (let [c (int (nth s k))] (and (>= c 48) (<= c 57)))))

(defn -numeric-token? [tok]
  (and (= (first tok) :field)
       (let [c (nth tok 1)]
         (or (not (nil? (cs/index-of "yYdDFwWHkKhmsSu" c)))
             (and (or (= c "M") (= c "L")) (< (nth tok 2) 3))))))

(defn -match-names
  "the longest of names matching s at k case-insensitively: [index end] or nil"
  [s k names]
  (let [low (cs/lower-case (subs s k))]
    (loop [j 0 best nil blen 0]
      (if (>= j (count names))
        (if (nil? best) nil [best (+ k blen)])
        (let [nm (cs/lower-case (nth names j))
              l  (count nm)]
          (if (and (> l blen) (<= l (count low)) (= nm (subs low 0 l)))
            (recur (+ j 1) j l)
            (recur (+ j 1) best blen)))))))

(defn -parse-number
  "digits of s from k (a leading '-' allowed): exactly n of them when n > 0, else as many as there are;
   [value end] or nil"
  [s k n]
  (let [neg (and (< k (count s)) (= (-ch s k) "-") (-digit-at? s (+ k 1)))
        k0  (if neg (+ k 1) k)
        lim (if (> n 0) (min (count s) (+ k0 n)) (count s))
        e   (loop [j k0] (if (and (< j lim) (-digit-at? s j)) (recur (+ j 1)) j))]
    (if (= e k0)
      nil
      [(if neg (- (parse-long (subs s k0 e))) (parse-long (subs s k0 e))) e])))

(defn -parse-numeric-zone
  "the JDK's subParseNumericZone: hh[[:]mm] at k with sign; n the X count (0 for z/Z), colon? a ':' between;
   [offset-ms end] or nil"
  [s k sign n colon?]
  (if (not (-digit-at? s k))
    nil
    (let [two (-digit-at? s (+ k 1))]
      (if (and (not two) (or (> n 0) (not colon?)))
        nil
        (let [h  (parse-long (subs s k (if two (+ k 2) (+ k 1))))
              k2 (if two (+ k 2) (+ k 1))]
          (if (> h 23)
            nil
            (if (= n 1)
              [(* sign h 3600000) k2]
              (let [k3 (if colon? (if (and (< k2 (count s)) (= (-ch s k2) ":")) (+ k2 1) -1) k2)]
                (if (and (>= k3 0) (-digit-at? s k3) (-digit-at? s (+ k3 1)))
                  (let [m (parse-long (subs s k3 (+ k3 2)))]
                    (if (> m 59) nil [(* sign (+ (* h 3600000) (* m 60000))) (+ k3 2)]))
                  nil)))))))))

(def -name-order ["UTC" "GMT" "America/New_York" "America/Chicago" "America/Denver" "America/Phoenix"
                  "America/Los_Angeles" "Europe/London" "Europe/Paris" "Europe/Berlin" "Asia/Tokyo"
                  "Asia/Shanghai" "Asia/Kolkata" "Australia/Sydney"])

(defn -parse-zone-name
  "a zone name or abbreviation at k: the formatter's own zone first, then the table's — [zone-id name-index end]
   with name-index 0/1 short std/dst, 2/3 long std/dst; or nil"
  [s k own]
  (loop [ids (cons own -name-order)]
    (if (empty? ids)
      nil
      (let [names (get (tz/-info (first ids)) :names)
            m     (-match-names s k [(nth names 0) (nth names 2) (nth names 1) (nth names 3)])]
        (if (nil? m)
          (recur (rest ids))
          [(first ids) (nth [0 2 1 3] (first m)) (second m)])))))

(defn -parse-field
  "one field token at k: [sets end zone-id?] where sets is a vector of [field value] in the order set, or nil"
  [st s k c n obey]
  (let [k (loop [j k] (if (and (< j (count s)) (or (= (-ch s j) " ") (= (-ch s j) "\t"))) (recur (+ j 1)) j))
        num (fn [] (-parse-number s k (if obey n 0)))]
    (cond
      (>= k (count s)) nil
      (= c "G") (let [m (-match-names s k ["BC" "AD"])] (if (nil? m) nil [[[0 (first m)]] (second m)]))
      (or (= c "y") (= c "Y"))
        (let [r (num)]
          (if (nil? r)
            nil
            (let [v (first r) e (second r)]
              (if (and (<= n 2) (= (- e k) 2) (-digit-at? s k) (-digit-at? s (+ k 1)))
                (let [cy  (get st :century-year)
                      amb (mod cy 100)
                      y   (+ v (* (quot cy 100) 100) (if (< v amb) 100 0))]
                  [[[1 y]] e (= v amb)])
                [[[1 v]] e]))))
      (and (or (= c "M") (= c "L")) (>= n 3))
        (let [m (or (-match-names s k tz/-month-names) (-match-names s k tz/-month-short))]
          (if (nil? m) nil [[[2 (first m)]] (second m)]))
      (or (= c "M") (= c "L")) (let [r (num)] (if (nil? r) nil [[[2 (- (first r) 1)]] (second r)]))
      (= c "E") (let [m (or (-match-names s k tz/-day-names) (-match-names s k tz/-day-short))]
                  (if (nil? m) nil [[[7 (+ (first m) 1)]] (second m)]))
      (= c "a") (let [m (-match-names s k ["AM" "PM"])] (if (nil? m) nil [[[9 (first m)]] (second m)]))
      (= c "u") (let [r (num)] (if (nil? r) nil [[[7 (+ (mod (first r) 7) 1)]] (second r)]))
      (= c "k") (let [r (num)] (if (nil? r) nil [[[11 (if (= (first r) 24) 0 (first r))]] (second r)]))
      (= c "h") (let [r (num)] (if (nil? r) nil [[[10 (if (= (first r) 12) 0 (first r))]] (second r)]))
      (or (= c "z") (= c "Z"))
        (let [c0 (-ch s k)]
          (cond
            (or (= c0 "+") (= c0 "-"))
              (let [r (-parse-numeric-zone s (+ k 1) (if (= c0 "-") -1 1) 0 false)]
                (if (nil? r) nil [[[15 (first r)] [16 0]] (second r)]))
            (and (<= (+ k 3) (count s)) (= "gmt" (cs/lower-case (subs s k (+ k 3)))))
              (let [k2 (+ k 3)
                    c1 (if (< k2 (count s)) (-ch s k2) "")]
                (if (or (= c1 "+") (= c1 "-"))
                  (let [r (-parse-numeric-zone s (+ k2 1) (if (= c1 "-") -1 1) 0 true)]
                    (if (nil? r) nil [[[15 (first r)] [16 0]] (second r)]))
                  [[[15 0] [16 0]] k2]))
            :else
              (let [m (-parse-zone-name s k (get (get st :zone) :id))]
                (if (nil? m)
                  nil
                  (let [info (tz/-info (nth m 0))
                        names (get info :names)
                        same (= (nth names 0) (nth names 1))
                        dst-name (or (= (nth m 1) 1) (= (nth m 1) 3))]
                    [(if (or same (and dst-name (= (get info :dst) 0))) [] [[16 (if dst-name (get info :dst) 0)]])
                     (nth m 2) nil (nth m 0)])))))
      (= c "X")
        (let [c0 (-ch s k)]
          (cond (= c0 "Z") [[[15 0] [16 0]] (+ k 1)]
                (or (= c0 "+") (= c0 "-"))
                  (let [r (-parse-numeric-zone s (+ k 1) (if (= c0 "-") -1 1) n (= n 3))]
                    (if (nil? r) nil [[[15 (first r)] [16 0]] (second r)]))
                :else nil))
      :else
        (let [r (num)
              f (cond (= c "d") 5 (= c "D") 6 (= c "F") 8 (= c "w") 3 (= c "W") 4 (= c "H") 11 (= c "K") 10
                      (= c "m") 12 (= c "s") 13 (= c "S") 14 :else nil)]
          (if (or (nil? r) (nil? f)) nil [[[f (first r)]] (second r)])))))

(defn -unparseable [s at]
  (throw (i/construct "java.text.ParseException" (str "Unparseable date: \"" s "\"") at)))

(defn -parse
  "DateFormat.parse(String): the Date the text names under the pattern (text after the pattern is ignored)"
  [this s]
  (when (not (string? s)) (i/throw! "java.lang.NullPointerException" nil))
  (let [a  (get this :state)
        st (deref a)
        toks (get st :tokens)
        r  (loop [ti 0 k 0 sets [] amb false zone nil]
             (if (>= ti (count toks))
               [sets k amb zone]
               (let [tok (nth toks ti)]
                 (if (= (first tok) :lit)
                   (let [lit (second tok) e (+ k (count lit))]
                     (if (and (<= e (count s)) (= lit (subs s k e)))
                       (recur (+ ti 1) e sets amb zone)
                       (-unparseable s k)))
                   (let [obey (and (< (+ ti 1) (count toks)) (-numeric-token? (nth toks (+ ti 1))))
                         p (-parse-field st s k (nth tok 1) (nth tok 2) obey)]
                     (if (nil? p)
                       (-unparseable s k)
                       (recur (+ ti 1) (second p) (into sets (first p))
                              (or amb (= true (nth p 2 nil))) (or (nth p 3 nil) zone))))))))
        sets (nth r 0)
        amb  (nth r 2)
        zone (if (nil? (nth r 3)) (get st :zone) (tz/getTimeZone (nth r 3)))
        build (fn [extra-years]
                (let [c (gc/-calendar (tz/-utc-of-local zone 0) zone)]
                  (swap! (get c :state) (fn [x] (assoc x :lenient (get st :lenient))))
                  (doseq [fv sets]
                    (gc/-set! c (first fv) (if (= (first fv) 1) (+ (second fv) extra-years) (second fv))))
                  (try (gc/-millis c)
                       (catch :default e (-unparseable s 0)))))]
    (when (not (nil? (nth r 3))) (reset! a (assoc st :zone zone)))
    (let [t (build 0)
          t (if (and amb (< t (get st :century))) (build 100) t)]
      (java.util.Date/-date t))))

;; ── the formatter ─────────────────────────────────────────────────────────────────────────────────────────────
(defn -century-start
  "the default two-digit-year start: 80 years before now ([ms year])"
  []
  (let [now (arm/currentTimeMillis)
        c   (gc/-calendar now (tz/getDefault))]
    (gc/-add! c 1 -80)
    [(gc/-millis c) (gc/-get c 1)]))

(defn -new [p]
  (let [cs0 (-century-start)]
    (i/new-object "java.text.SimpleDateFormat"
                  {:state (atom {:pattern p :tokens (-compile p) :zone (tz/getDefault) :lenient true
                                 :century (first cs0) :century-year (second cs0)})})))

(defn -st [this] (deref (get this :state)))

(i/register-class! "java.text.SimpleDateFormat"
  {:super "java.text.DateFormat"
   :interfaces []
   :ctor (fn
           ([] (-new "M/d/yy, h:mm a"))
           ([p] (-new p))
           ([p locale] (-new p)))
   :methods
   {"format"          (fn [this x] (-format this x))
    "parse"           (fn [this s] (-parse this s))
    "parseObject"     (fn [this s] (-parse this s))
    "toPattern"       (fn [this] (get (-st this) :pattern))
    "toLocalizedPattern" (fn [this] (get (-st this) :pattern))
    "applyPattern"    (fn [this p] (let [t (-compile p)] (swap! (get this :state) (fn [st] (assoc st :pattern p :tokens t))) nil))
    "applyLocalizedPattern" (fn [this p] (let [t (-compile p)] (swap! (get this :state) (fn [st] (assoc st :pattern p :tokens t))) nil))
    "getTimeZone"     (fn [this] (get (-st this) :zone))
    "setTimeZone"     (fn [this z] (swap! (get this :state) (fn [st] (assoc st :zone z))) nil)
    "isLenient"       (fn [this] (get (-st this) :lenient))
    "setLenient"      (fn [this b] (swap! (get this :state) (fn [st] (assoc st :lenient (boolean b)))) nil)
    "getCalendar"     (fn [this] (gc/-calendar (arm/currentTimeMillis) (get (-st this) :zone)))
    "set2DigitYearStart" (fn [this d]
                           (let [t (i/invoke d "getTime")
                                 c (gc/-calendar t (get (-st this) :zone))]
                             (swap! (get this :state) (fn [st] (assoc st :century t :century-year (gc/-get c 1))))
                             nil))
    "get2DigitYearStart" (fn [this] (java.util.Date/-date (get (-st this) :century)))
    "clone"           (fn [this] (i/new-object "java.text.SimpleDateFormat" {:state (atom (-st this))}))
    "equals"          (fn [this o]
                        (and (map? o) (= (get o :vs-type) "java.text.SimpleDateFormat")
                             (= (get (-st this) :pattern) (get (-st o) :pattern))))
    "hashCode"        (fn [this] (hash (get (-st this) :pattern)))}})

(ns java.util.UUID
  "java.util.UUID — the JDK surface (UP1 A6c; A6-CONTRACT.md §4). A UUID is the value
   {:vs-type \"java.util.UUID\" :uuid \"<canonical lowercase text>\"}: equal by value, as UUID.equals compares its
   two longs. The proposed one model for packet C5's uuid / random-uuid / parse-uuid / #uuid (a UUID in Clojure IS a
   java.util.UUID), so (class u), (.toString u) and = agree whichever produced it.

   fromString parses as the JDK does (five dash-separated hex fields, each masked to its width — \"1-1-1-1-1\" is
   00000001-0001-0001-0001-000000000001; more than 36 characters, or not four dashes, is IllegalArgumentException);
   hashCode, compareTo (signed, most significant long first), version and variant are computed exactly from the
   128 bits as four 32-bit words. getMostSignificantBits / getLeastSignificantBits answer the nearest double past
   2^53 (no 64-bit long: A2).

   Named limits: randomUUID draws its 122 bits from java.util.Random seeded by the nanoTime arm — this runtime has
   no WASI random_get arm (a program-runtime arm and a bake would add one), so it is not cryptographically strong;
   nameUUIDFromBytes (MD5) is not carried." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as cs]
            [java.util.Random]))

(def -hex-digits "0123456789abcdef")

(defn -hex-value
  "the value of one hex digit (either case), or nil"
  [c]
  (let [k (cs/index-of -hex-digits (cs/lower-case c))] k))

(defn -hex
  "n (0 <= n < 2^53) as lowercase hex, left-padded with zeros to width w"
  [n w]
  (let [s (if (= n 0) "0"
              (loop [u n out ""]
                (if (= u 0) out (recur (quot u 16) (str (subs -hex-digits (mod u 16) (+ (mod u 16) 1)) out)))))]
    (loop [s s] (if (< (count s) w) (recur (str "0" s)) s))))

(defn -parse-field
  "Long.parseLong(field, 16) masked to its last `width` hex digits, as width hex digits; NumberFormatException as the
   JDK raises it for a field that is no hex number"
  [name field width]
  (let [neg  (and (> (count field) 0) (= (subs field 0 1) "-"))
        body (if (or neg (and (> (count field) 0) (= (subs field 0 1) "+"))) (subs field 1) field)]
    (when (= (count field) 0)
      (i/throw! "java.lang.NumberFormatException" "For input string: \"\" under radix 16"))
    (let [start (- (count field) (count body))
          bad   (first (filter (fn [k] (nil? (-hex-value (subs body k (+ k 1))))) (range (count body))))
          at    (cond (= (count body) 0) start
                      (not (nil? bad)) (+ start bad)
                      (> (count body) 16) (+ start 16)
                      :else nil)]
      (when (not (nil? at))
        (i/throw! "java.lang.NumberFormatException" (str "Error at index " at " in: \"" field "\""))))
    (let [digits (cs/lower-case (if (> (count body) width) (subs body (- (count body) width)) body))
          padded (loop [s digits] (if (< (count s) width) (recur (str "0" s)) s))]
      (if neg
        ;; the two's complement of the low `width` digits: 16^width - v, as width digits
        (let [chunks (map (fn [k] (-hex-value (subs padded k (+ k 1)))) (range width))
              inv    (map (fn [d] (- 15 d)) chunks)
              ;; (~v + 1) over the digits, carrying from the right
              r      (loop [ds (vec (reverse inv)) k 0 carry 1 out []]
                       (if (>= k (count ds))
                         (reverse out)
                         (let [s (+ (nth ds k) carry)] (recur ds (+ k 1) (quot s 16) (conj out (mod s 16))))))]
          (cs/join "" (map (fn [d] (subs -hex-digits d (+ d 1))) r)))
        padded))))

(defn -of-text [t] (i/new-object "java.util.UUID" {:uuid t}))

(defn fromString
  "UUID/fromString"
  [name]
  (when (nil? name) (i/throw! "java.lang.NullPointerException" nil))
  (when (> (count name) 36) (i/throw! "java.lang.IllegalArgumentException" "UUID string too large"))
  (let [parts (cs/split name #"-" -1)]
    (when (not (= 5 (count parts))) (i/throw! "java.lang.IllegalArgumentException" (str "Invalid UUID string: " name)))
    (-of-text (cs/join "-" [(-parse-field name (nth parts 0) 8) (-parse-field name (nth parts 1) 4)
                            (-parse-field name (nth parts 2) 4) (-parse-field name (nth parts 3) 4)
                            (-parse-field name (nth parts 4) 12)]))))

(defn -long->hex16
  "a long (exact below 2^53 in magnitude) as 16 hex digits of its two's complement"
  [x]
  (let [q  (quot x 4294967296)
        hi (if (and (neg? x) (not (= (* q 4294967296) x))) (- q 1) q)
        lo (- x (* hi 4294967296))]
    (str (-hex (if (neg? hi) (+ hi 4294967296) hi) 8) (-hex lo 8))))

(defn -of-longs [msb lsb]
  (let [m (-long->hex16 msb) l (-long->hex16 lsb)]
    (-of-text (str (subs m 0 8) "-" (subs m 8 12) "-" (subs m 12 16) "-" (subs l 0 4) "-" (subs l 4 16)))))

(defn -words
  "the 128 bits as four unsigned 32-bit words [msb-hi msb-lo lsb-hi lsb-lo]"
  [u]
  (let [h (cs/replace (get u :uuid) "-" "")
        w (fn [k] (reduce (fn [acc j] (+ (* acc 16) (-hex-value (subs h j (+ j 1))))) 0 (range k (+ k 8))))]
    [(w 0) (w 8) (w 16) (w 24)]))

(defn -signed32 [x] (if (>= x 2147483648) (- x 4294967296) x))

(defn -long-of [hi lo] (+ (* (-signed32 hi) 4294967296) lo))

(defn -cmp [a b] (cond (< a b) -1 (> a b) 1 :else 0))

(defn -compare [u v]
  (let [a (-words u) b (-words v)
        c (-cmp (-signed32 (nth a 0)) (-signed32 (nth b 0)))]
    (if (not (= c 0)) c
        (let [c (-cmp (nth a 1) (nth b 1))]
          (if (not (= c 0)) c
              (let [c (-cmp (-signed32 (nth a 2)) (-signed32 (nth b 2)))]
                (if (not (= c 0)) c (-cmp (nth a 3) (nth b 3)))))))))

(defn -nibble [u k] (-hex-value (subs (cs/replace (get u :uuid) "-" "") k (+ k 1))))

(defn -variant
  "UUID.variant(): 0 (NCS), 2 (Leach-Salz), 6 (Microsoft), 7 (reserved), from the top bits of the 17th digit"
  [u]
  (let [n (-nibble u 16)]
    (cond (< n 8) 0 (< n 12) 2 (< n 14) 6 :else 7)))

(def -rng (atom nil))

(defn randomUUID
  "UUID/randomUUID: a version 4, IETF-variant UUID (see the named limit on its randomness above)"
  []
  (when (nil? (deref -rng)) (reset! -rng (i/construct "java.util.Random")))
  (let [r (deref -rng)
        w (fn [] (let [x (i/invoke r "nextInt")] (if (neg? x) (+ x 4294967296) x)))
        a (w) b (w) c (w) d (w)
        b (+ (* (quot b 65536) 65536) 16384 (mod b 4096))
        c (+ 2147483648 (mod c 1073741824))]
    (-of-text (str (-hex a 8) "-" (-hex (quot b 65536) 4) "-" (-hex (mod b 65536) 4) "-"
                   (-hex (quot c 65536) 4) "-" (str (-hex (mod c 65536) 4) (-hex d 8))))))

(defn nameUUIDFromBytes [bytes]
  (i/throw! "java.lang.UnsupportedOperationException" "UUID.nameUUIDFromBytes needs MD5, which is not carried"))

(defn -time-based! [u]
  (when (not (= 1 (-nibble u 12))) (i/throw! "java.lang.UnsupportedOperationException" "Not a time-based UUID")))

(i/register-class! "java.util.UUID"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable" "java.lang.Comparable"]
   :ctor (fn [msb lsb] (-of-longs msb lsb))
   :methods
   {"toString"  (fn [this] (get this :uuid))
    "equals"    (fn [this o] (and (map? o) (= (get o :vs-type) "java.util.UUID") (= (get o :uuid) (get this :uuid))))
    "hashCode"  (fn [this] (let [w (-words this)]
                             (bit-xor (bit-xor (nth w 0) (nth w 2)) (bit-xor (nth w 1) (nth w 3)))))
    "compareTo" (fn [this o] (-compare this o))
    "version"   (fn [this] (-nibble this 12))
    "variant"   (fn [this] (-variant this))
    "getMostSignificantBits"  (fn [this] (let [w (-words this)] (-long-of (nth w 0) (nth w 1))))
    "getLeastSignificantBits" (fn [this] (let [w (-words this)] (-long-of (nth w 2) (nth w 3))))
    "timestamp" (fn [this]
                  (-time-based! this)
                  (let [h (cs/replace (get this :uuid) "-" "")
                        t (str (subs h 13 16) (subs h 8 12) (subs h 0 8))]
                    (reduce (fn [acc j] (+ (* acc 16) (-hex-value (subs t j (+ j 1))))) 0 (range 15))))
    "clockSequence" (fn [this]
                      (-time-based! this)
                      (let [h (cs/replace (get this :uuid) "-" "")]
                        (mod (reduce (fn [acc j] (+ (* acc 16) (-hex-value (subs h j (+ j 1))))) 0 (range 16 20)) 16384)))
    "node"      (fn [this]
                  (-time-based! this)
                  (let [h (cs/replace (get this :uuid) "-" "")]
                    (reduce (fn [acc j] (+ (* acc 16) (-hex-value (subs h j (+ j 1))))) 0 (range 20 32))))}})

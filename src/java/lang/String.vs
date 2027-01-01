(ns java.lang.String
  "java.lang.String — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). A ValueScript string is a java.lang.String; its methods are registered
   on \"java.lang.String\" with the JDK's semantics, whichever of them the host legs also serve.

   A Java string is a sequence of UTF-16 code units, so lengths and indices here count UTF-16 units (a
   character outside the BMP is two), whatever ValueScript's own count / subs / nth count. A char (charAt,
   toCharArray) is a ValueScript char — its own value class (UP1 A1), never a one-character string. Case mapping is java.lang.Character's (ß upper-cases to SS, as String.toUpperCase does); the
   regex methods are thin adapters over ValueScript's own regex (re-pattern, clojure.string/split and
   replace, whose replacement strings already read $n as Java's do). getBytes and the byte constructors are
   java.nio.charset.Charset's codec — the one every byte<->text door shares (the A6 single-codec decision): every
   charset it serves, the JDK's malformed-input replacement, byte[] as a vector of signed numbers." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.lang.Object :as o]
            [java.lang.Character :as c]
            [java.nio.charset.arraybytes :as ab]
            [java.nio.charset.Charset :as cs]))

;; ── UTF-16 units ─────────────────────────────────────────────────────────────────────────────────────
(defn units
  "the UTF-16 code units of the string s"
  [s]
  (reduce (fn [acc p]
            (if (> p 65535)
              (let [v (- p 65536)] (conj (conj acc (+ 55296 (quot v 1024))) (+ 56320 (rem v 1024))))
              (conj acc p)))
          []
          (map int s)))

(defn code-points
  "the code points of a vector of UTF-16 units (a surrogate pair is one; a lone surrogate is itself)"
  [us]
  (let [n (count us)]
    (loop [k 0 acc []]
      (if (>= k n)
        acc
        (let [u (nth us k)]
          (if (and (>= u 55296) (<= u 56319) (< (+ k 1) n)
                   (>= (nth us (+ k 1)) 56320) (<= (nth us (+ k 1)) 57343))
            (recur (+ k 2) (conj acc (+ 65536 (* (- u 55296) 1024) (- (nth us (+ k 1)) 56320))))
            (recur (+ k 1) (conj acc u))))))))

(defn from-units
  "the string of a vector of UTF-16 units"
  [us]
  (apply str (map char (code-points us))))

;; THE ASCII ARMS. A method below that reads `units` builds a vector of the whole text at each call. Of a text that is all
;; ASCII a byte is a unit, so those arms read the text itself, by byte: `count`, `subs` and clojure.string's searches are the
;; byte rows in a {:vs/lang true} namespace. vs.core/char-count is the count of units of any text, kept with the text.
(defn all-ascii?
  "is every char of the string s ASCII, without reading them"
  [s]
  (= (count s) (vs.core/char-count s)))

;; ── arguments and exceptions ─────────────────────────────────────────────────────────────────────────
(defn npe! [msg] (i/throw! "java.lang.NullPointerException" msg))

(defn sioobe! [msg] (i/throw! "java.lang.StringIndexOutOfBoundsException" msg))

(defn cast-string!
  [x]
  (i/throw! "java.lang.ClassCastException"
            (str "class " (i/class-name-of x) " cannot be cast to class java.lang.String")))

(defn cs-arg!
  "a CharSequence argument as a string: nil is NullPointerException (naming the parameter `param` as the JDK's
   helpful message does), a StringBuilder its content, a non-CharSequence ClassCastException"
  [x param]
  (cond (string? x) x
        (nil? x) (npe! (str "Cannot invoke \"java.lang.CharSequence.toString()\" because \"" param "\" is null"))
        (and (i/java-object? x) (i/instance-of? "java.lang.CharSequence" x)) (i/invoke x "toString")
        :else (cast-string! x)))

(defn needle-units
  "the units a search looks for: a string's, a char's, or an int code point's"
  [x param]
  (cond (number? x) (if (> x 65535) (units (str (char x))) [x])
        (char? x) (units (str x))
        :else (units (cs-arg! x param))))

;; ── searching ────────────────────────────────────────────────────────────────────────────────────────
(defn match-at?
  [hay needle k]
  (let [m (count needle)]
    (loop [j 0]
      (cond (= j m) true
            (not= (nth hay (+ k j)) (nth needle j)) false
            :else (recur (+ j 1))))))

(defn index-of-units
  "String.indexOf over units: the first index >= from where needle occurs, else -1"
  [hay needle from]
  (let [n (count hay)
        m (count needle)
        from (if (< from 0) 0 from)]
    (if (> from n)
      (if (= m 0) n -1)
      (loop [k from]
        (cond (> (+ k m) n) -1
              (match-at? hay needle k) k
              :else (recur (+ k 1)))))))

(defn last-index-of-units
  "String.lastIndexOf over units: the last index <= from where needle occurs, else -1"
  [hay needle from]
  (let [n (count hay)
        m (count needle)
        start (if (> from (- n m)) (- n m) from)]
    (loop [k start]
      (cond (< k 0) -1
            (match-at? hay needle k) k
            :else (recur (- k 1))))))

(defn needle-text
  "needle-units as a string, for a search of an ASCII text; nil for a number that is no ASCII character: it is not there"
  [x param]
  (cond (number? x) (if (and (>= x 0) (< x 128)) (str (char x)) nil)
        (char? x) (str x)
        :else (cs-arg! x param)))

(defn index-of-ascii
  "index-of-units of the ASCII text s"
  [s x from]
  (let [t (needle-text x "str") n (count s) from (if (< from 0) 0 from)]
    (cond (nil? t) -1
          (= t "") (if (> from n) n from)
          (>= from n) -1
          :else (let [k (clojure.string/index-of s t from)] (if (nil? k) -1 k)))))

(defn last-index-of-ascii
  "last-index-of-units of the ASCII text s"
  [s x from]
  (let [t (needle-text x "str") n (count s)]
    (cond (nil? t) -1
          (< from 0) -1
          (= t "") (if (> from n) n from)
          :else (let [k (clojure.string/last-index-of s t from)] (if (nil? k) -1 k)))))

(defn indexOf*
  ([s x] (indexOf* s x 0))
  ([s x from] (if (all-ascii? s) (index-of-ascii s x from) (index-of-units (units s) (needle-units x "str") from))))

(defn lastIndexOf*
  ([s x] (lastIndexOf* s x (vs.core/char-count s)))
  ([s x from] (if (all-ascii? s) (last-index-of-ascii s x from) (last-index-of-units (units s) (needle-units x "str") from))))

(defn starts-with?*
  ([s prefix] (starts-with?* s prefix 0))
  ([s prefix off]
   (let [p (cs-arg! prefix "prefix")]
     (if (all-ascii? s)
       (if (= off 0)
         (clojure.string/starts-with? s p)
         (and (>= off 0) (<= (+ off (count p)) (count s)) (= p (subs s off (+ off (count p))))))
       (let [us (units s) ps (units p)]
         (and (>= off 0) (<= (+ off (count ps)) (count us)) (match-at? us ps off)))))))

(defn ends-with?*
  [s suffix]
  (let [p (cs-arg! suffix "suffix")]
    (if (all-ascii? s)
      (clojure.string/ends-with? s p)
      (let [us (units s) ps (units p)]
        (and (<= (count ps) (count us)) (match-at? us ps (- (count us) (count ps))))))))

;; ── slicing ──────────────────────────────────────────────────────────────────────────────────────────
(defn char-at
  "String.charAt: StringIndexOutOfBoundsException \"Index k out of bounds for length n\" (JDK 21)"
  [s k]
  (let [n (vs.core/char-count s)]
    (cond (or (< k 0) (>= k n)) (sioobe! (str "Index " k " out of bounds for length " n))
          (= n (count s)) (char (.charCodeAt s k))
          :else (char (nth (units s) k)))))

(defn substring*
  "String.substring(begin) / (begin, end): StringIndexOutOfBoundsException \"begin b, end e, length n\""
  ([s b] (substring* s b (vs.core/char-count s)))
  ([s b e]
   (let [n (vs.core/char-count s)]
     (cond (or (< b 0) (> b e) (> e n)) (sioobe! (str "begin " b ", end " e ", length " n))
           (= n (count s)) (subs s b e)
           :else (from-units (subvec (units s) b e))))))

(defn code-point-at
  [s k]
  (let [us (units s) n (count us)]
    (if (or (< k 0) (>= k n))
      (sioobe! (str "Index " k " out of bounds for length " n))
      (let [u (nth us k)]
        (if (and (>= u 55296) (<= u 56319) (< (+ k 1) n) (>= (nth us (+ k 1)) 56320) (<= (nth us (+ k 1)) 57343))
          (+ 65536 (* (- u 55296) 1024) (- (nth us (+ k 1)) 56320))
          u)))))

;; ── case and whitespace ──────────────────────────────────────────────────────────────────────────────
(defn upper-case*
  "String.toUpperCase: each code point's Character.toUpperCase, ß as SS"
  [s]
  (if (all-ascii? s)
    (clojure.string/upper-case s)
    (apply str (map (fn [p] (if (= p 223) "SS" (str (char (c/upper-cp p))))) (code-points (units s))))))

(defn lower-case*
  "String.toLowerCase: each code point's Character.toLowerCase"
  [s]
  (if (all-ascii? s)
    (clojure.string/lower-case s)
    (apply str (map (fn [p] (str (char (c/lower-cp p)))) (code-points (units s))))))

(defn trim-by
  "s without the units at either end (or just the start / end) that `drop?` accepts"
  [s drop? at-start at-end]
  (let [ascii (all-ascii? s)
        us (if ascii nil (units s))
        n (if ascii (count s) (count us))
        at (if ascii (fn [k] (.charCodeAt s k)) (fn [k] (nth us k)))
        a (if at-start (loop [a 0] (if (and (< a n) (drop? (at a))) (recur (+ a 1)) a)) 0)
        b (if at-end (loop [b n] (if (and (> b a) (drop? (at (- b 1)))) (recur (- b 1)) b)) n)]
    (cond (and (= a 0) (= b n)) s
          ascii (subs s a b)
          :else (from-units (subvec us a b)))))

(defn control-or-space? [u] (<= u 32))

(defn blank?*
  "String.isBlank: no character but Character.isWhitespace's"
  [s]
  (if (all-ascii? s)
    (let [n (count s)]
      (loop [i 0]
        (cond (= i n) true
              (c/whitespace-cp? (.charCodeAt s i)) (recur (+ i 1))
              :else false)))
    (every? c/whitespace-cp? (code-points (units s)))))

;; ── comparison ───────────────────────────────────────────────────────────────────────────────────────
(defn string-arg!
  [x]
  (cond (string? x) x
        (nil? x) (npe! "Cannot read field \"value\" because \"anotherString\" is null")
        :else (cast-string! x)))

(defn compare-units
  "String.compareTo over units, each pair through `fold` first: the first difference, else the length's"
  [a b fold]
  (let [ascii (and (all-ascii? a) (all-ascii? b))
        x (if ascii a (units a)) y (if ascii b (units b)) n (count x) m (count y) k (if (< n m) n m)]
    (loop [j 0]
      (if (= j k)
        (- n m)
        (let [p (if ascii (.charCodeAt a j) (nth x j)) q (if ascii (.charCodeAt b j) (nth y j))]
          (if (= p q)
            (recur (+ j 1))
            (let [p (fold p) q (fold q)]
              (if (= p q) (recur (+ j 1)) (- p q)))))))))

(defn fold-case
  "the JDK's case-insensitive fold of a unit: Character.toLowerCase(Character.toUpperCase(u))"
  [u]
  (c/lower-cp (c/upper-cp u)))

(defn compareTo* [s o] (compare-units s (string-arg! o) (fn [u] u)))
(defn compareToIgnoreCase* [s o] (compare-units s (string-arg! o) fold-case))
(defn equalsIgnoreCase*
  [s o]
  (and (string? o) (= (vs.core/char-count s) (vs.core/char-count o)) (= 0 (compare-units s o fold-case))))

;; ── replacing and splitting (thin adapters over ValueScript's regex) ─────────────────────────────────
(defn replace*
  "String.replace(char, char) / (CharSequence, CharSequence): every occurrence, literally"
  [s target replacement]
  (let [t (cond (number? target) (str (char target)) (char? target) (str target) :else (cs-arg! target "target"))
        r (cond (number? replacement) (str (char replacement)) (char? replacement) (str replacement)
                :else (cs-arg! replacement "replacement"))]
    (if (= t "")
      (str r (apply str (map (fn [p] (str (char p) r)) (code-points (units s)))))
      (clojure.string/replace s t r))))

(defn regex-arg! [r] (if (nil? r) (npe! "Cannot invoke \"String.length()\" because \"regex\" is null") (re-pattern r)))

(defn split*
  ([s regex] (vec (clojure.string/split s (regex-arg! regex))))
  ([s regex limit] (vec (clojure.string/split s (regex-arg! regex) limit))))

;; ── encodings: java.nio.charset.Charset's codec, the one byte<->text implementation (the A6 decision) ─────────
(defn get-bytes
  "String.getBytes() — UTF-8 — and getBytes(charsetName | Charset): the bytes as a byte[] (signed numbers)"
  ([s] (cs/-byte-array (cs/-encode "UTF-8" s)))
  ([s charset]
   (if (nil? charset)
     (npe! "charsetName")
     (cs/-byte-array (cs/-encode (cs/-canonical charset "java.io.UnsupportedEncodingException") s)))))

(defn decode-bytes
  "the string the bytes `bs` (a byte[]) encode in `charset` (a name or a Charset), malformed input replaced; of a
   byte[], the `len` bytes from `offset` alone, a range outside it String's StringIndexOutOfBoundsException, the JVM's words"
  ([bs charset]
   (if (nil? charset)
     (npe! "charsetName")
     (cs/-decode (cs/-canonical charset "java.io.UnsupportedEncodingException") bs)))
  ([bs offset len charset]
   (if (nil? charset)
     (npe! "charsetName")
     (cs/-decode (cs/-canonical charset "java.io.UnsupportedEncodingException")
                 (or (ab/-array-bytes bs offset len)
                     (sioobe! (str "Range [" offset ", " offset " + " len ") out of bounds for length " (alength bs))))))))

;; ── statics ──────────────────────────────────────────────────────────────────────────────────────────
(defn char-array?
  "is x a char[] (class \"[C\": a Java array is a type of its own, UP1 finish unit 7) or a vector of chars"
  [x]
  (or (and (vector? x) (every? char? x))
      (= 7 (vs.core/rt-arr-kind x))))   ;; a builder's element kind 7: a char[] (vs.core, as vs.interop/class-name-of reads it)

(defn str-of
  "String.valueOf(Object): \"null\" for nil, a string itself, a number or a class instance its toString, any
   other value its str (a Clojure collection's toString is its printed form)"
  [x]
  (cond (nil? x) "null"
        (string? x) x
        (or (number? x) (i/java-object? x)) (str (i/invoke x "toString"))
        :else (str x)))

(defn valueOf
  "String.valueOf: \"null\" for nil, a char array's chars, else the value's toString"
  ([x] (if (char-array? x) (from-units (mapv int x)) (str-of x)))   ;; a surrogate pair one code point
  ([data offset cnt] (from-units (mapv int (subvec (vec data) offset (+ offset cnt))))))

(defn copyValueOf
  ([data] (apply str data))
  ([data offset cnt] (valueOf data offset cnt)))

(defn join
  "String.join(delimiter, elements…) / (delimiter, Iterable)"
  ([delim elems] (clojure.string/join (cs-arg! delim "delimiter") (map str-of (if (string? elems) [elems] elems))))
  ([delim a b] (join delim [a b]))
  ([delim a b c] (join delim [a b c]))
  ([delim a b c d] (join delim [a b c d])))

(defn format
  "String.format: clojure.core/format's (packet C1 owns the formatter)"
  ([fmt] (clojure.core/format fmt))
  ([fmt a] (clojure.core/format fmt a))
  ([fmt a b] (clojure.core/format fmt a b))
  ([fmt a b c] (clojure.core/format fmt a b c))
  ([fmt a b c d] (clojure.core/format fmt a b c d)))

(def CASE_INSENSITIVE_ORDER (fn [a b] (compareToIgnoreCase* a b)))

(defn new-string
  "the String constructors: () · (String) · (byte[]) · (char[]) · (StringBuilder) · (byte[], charset) ·
   (char[], offset, count) · (byte[], offset, length) · (byte[], offset, length, charset)"
  ([] "")
  ([x] (cond (nil? x) (npe! "Cannot invoke \"String.length()\" because \"original\" is null")
             (string? x) x
             (char-array? x) (from-units (mapv int x))   ;; a surrogate pair one code point (Character/toChars 128512)
             (vector? x) (decode-bytes x "UTF-8")
             (bytes? x) (decode-bytes x "UTF-8")   ;; a byte[] (UP1 finish unit 7: (String. (.getBytes s)) threw a CCE)
             (i/java-object? x) (str (i/invoke x "toString"))
             (sequential? x) (new-string (vec x))
             :else (cast-string! x)))
  ([bs cs] (decode-bytes (if (bytes? bs) bs (vec bs)) cs))
  ([data offset cnt] (cond (bytes? data) (decode-bytes data offset cnt "UTF-8")
                           (char-array? (vec data)) (valueOf data offset cnt)
                           :else (decode-bytes (subvec (vec data) offset (+ offset cnt)) "UTF-8")))
  ([bs offset len cs] (if (bytes? bs) (decode-bytes bs offset len cs) (decode-bytes (subvec (vec bs) offset (+ offset len)) cs))))

(i/register-class! "java.lang.String"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable" "java.lang.Comparable" "java.lang.CharSequence"]
   :ctor new-string
   :methods {"length"              (fn [this] (vs.core/char-count this))
             "isEmpty"             (fn [this] (= this ""))
             "isBlank"             blank?*
             "charAt"              (fn [this k] (char-at this k))
             "codePointAt"         (fn [this k] (code-point-at this k))
             "codePointCount"      (fn [this b e] (count (code-points (subvec (units this) b e))))
             "substring"           (fn ([this b] (substring* this b)) ([this b e] (substring* this b e)))
             "subSequence"         (fn [this b e] (substring* this b e))
             "indexOf"             (fn ([this x] (indexOf* this x)) ([this x from] (indexOf* this x from)))
             "lastIndexOf"         (fn ([this x] (lastIndexOf* this x)) ([this x from] (lastIndexOf* this x from)))
             "contains"            (fn [this x] (>= (indexOf* this (cs-arg! x "s")) 0))
             "startsWith"          (fn ([this p] (starts-with?* this p)) ([this p off] (starts-with?* this p off)))
             "endsWith"            (fn [this x] (ends-with?* this x))
             "equals"              (fn [this o] (and (string? o) (= this o)))
             "equalsIgnoreCase"    (fn [this o] (equalsIgnoreCase* this o))
             "contentEquals"       (fn [this o] (= this (cs-arg! o "cs")))
             "compareTo"           (fn [this o] (compareTo* this o))
             "compareToIgnoreCase" (fn [this o] (compareToIgnoreCase* this o))
             "concat"              (fn [this o]
                                     (cond (nil? o) (npe! "Cannot invoke \"String.isEmpty()\" because \"str\" is null")
                                           (string? o) (str this o)
                                           :else (cast-string! o)))
             "replace"             (fn [this a b] (replace* this a b))
             "replaceAll"          (fn [this regex r] (clojure.string/replace this (regex-arg! regex) (cs-arg! r "replacement")))
             "replaceFirst"        (fn [this regex r] (clojure.string/replace-first this (regex-arg! regex) (cs-arg! r "replacement")))
             "matches"             (fn [this regex] (some? (re-matches (regex-arg! regex) this)))
             "split"               (fn ([this regex] (split* this regex)) ([this regex limit] (split* this regex limit)))
             "toUpperCase"         (fn ([this] (upper-case* this)) ([this locale] (upper-case* this)))
             "toLowerCase"         (fn ([this] (lower-case* this)) ([this locale] (lower-case* this)))
             "trim"                (fn [this] (trim-by this control-or-space? true true))
             "strip"               (fn [this] (trim-by this c/whitespace-cp? true true))
             "stripLeading"        (fn [this] (trim-by this c/whitespace-cp? true false))
             "stripTrailing"       (fn [this] (trim-by this c/whitespace-cp? false true))
             "repeat"              (fn [this n]
                                     (if (< n 0)
                                       (i/throw! "java.lang.IllegalArgumentException" (str "count is negative: " n))
                                       (apply str (repeat n this))))
             "lines"               (fn [this] (let [v (clojure.string/split this (re-pattern "\r\n|\r|\n"))]
                                                (if (= v [""]) (list) (seq v))))
             "chars"               (fn [this] (seq (units this)))
             "codePoints"          (fn [this] (seq (code-points (units this))))
             "toCharArray"         (fn [this] (char-array (mapv char (units this))))   ;; a char[] (UP1 finish unit 7)
             "getBytes"            (fn ([this] (get-bytes this)) ([this cs] (get-bytes this cs)))
             "regionMatches"       (fn ([this toff other ooff len]
                                        (and (>= toff 0) (>= ooff 0)
                                             (<= (+ toff len) (count (units this))) (<= (+ ooff len) (count (units other)))
                                             (= (subvec (units this) toff (+ toff len)) (subvec (units other) ooff (+ ooff len)))))
                                       ([this ignore toff other ooff len]
                                        (and (>= toff 0) (>= ooff 0)
                                             (<= (+ toff len) (count (units this))) (<= (+ ooff len) (count (units other)))
                                             (if ignore
                                               (= (mapv fold-case (subvec (units this) toff (+ toff len)))
                                                  (mapv fold-case (subvec (units other) ooff (+ ooff len))))
                                               (= (subvec (units this) toff (+ toff len)) (subvec (units other) ooff (+ ooff len)))))))
             "formatted"           (fn ([this] (clojure.core/format this)) ([this a] (clojure.core/format this a))
                                       ([this a b] (clojure.core/format this a b)) ([this a b c] (clojure.core/format this a b c)))
             "intern"              (fn [this] this)
             "hashCode"            (fn [this] (o/string-hash this))
             "toString"            (fn [this] this)}})

;; Clojure's view of a CharSequence (vs.interop -clojure-view, clojure.lang.RT): count its length, nth its charAt (or the
;; not-found), seq its chars, nothing to get. Here and not in StringBuilder.vs: a file that registers a class every program
;; with a string has is compiled in front of each of them (vs.main.java java-libs rule 4). MEASURED before (main
;; 5febf4addbf, host_collections_test.vs): (count sb) 3, the number of its fields, and nth a throw
(i/register-class! "java.lang.CharSequence"
  {:clj {"count"       (fn [this] (i/invoke this "length"))
         "seq"         (fn [this] (seq (i/invoke this "toString")))
         "nth"         (fn
                         ([this k] (i/invoke this "charAt" k))
                         ([this k d] (if (and (>= k 0) (< k (i/invoke this "length"))) (i/invoke this "charAt" k) d)))
         "valAt"       (fn ([this k] (i/class-key this k nil)) ([this k d] (i/class-key this k d)))
         "containsKey" (fn [this k]
                         (i/throw! "java.lang.IllegalArgumentException"
                                   (str "contains? not supported on type: " (i/class-name-of this))))}})

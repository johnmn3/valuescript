(ns java.lang.Character
  "java.lang.Character — the JDK surface Clojure programs call (UP1 A6a; the clinj model, contract
   test/up1-conformance/A6-CONTRACT.md). A char is a ValueScript char, its own value class (UP1 A1); every
   static takes a char or an int code point, and answers in kind: toUpperCase of a char is a char, of an int
   an int.

   The Unicode properties are tables of ranges, not the full Unicode database: ASCII and Latin-1 exactly, and
   the scripts' blocks (Latin Extended, Greek, Cyrillic, Armenian, Hebrew, Arabic, Devanagari, CJK, kana,
   Hangul, the fullwidth forms) for letters; every decimal-digit (Nd) block the JDK's digit() reads for
   digits; the case pairs of Latin-1, Latin Extended-A, Greek, Cyrillic, Armenian and the fullwidth Latin
   letters for case mapping." {:vs/lang true}
  (:require [vs.interop :as i]))

(def MIN_RADIX 2)
(def MAX_RADIX 36)
(def MIN_CODE_POINT 0)
(def MAX_CODE_POINT 1114111)
(def MIN_SUPPLEMENTARY_CODE_POINT 65536)
(def MIN_HIGH_SURROGATE (char 55296))
(def MAX_HIGH_SURROGATE (char 56319))
(def MIN_LOW_SURROGATE (char 56320))
(def MAX_LOW_SURROGATE (char 57343))
(def SIZE 16)
(def BYTES 2)
;; Long/TYPE and its kin: the primitive class (Clojure's `(make-array Long/TYPE 2 3)` reads the name to pick the array's kind; L09 C11)
(def TYPE (i/class-for "char"))

(defn cp
  "the code point of a char or an int (a one-character string reads as its char)"
  [c]
  (cond (char? c) (int c)
        (string? c) (int c)
        (number? c) c
        (nil? c) (i/throw! "java.lang.NullPointerException" nil)
        :else (i/throw! "java.lang.ClassCastException"
                        (str "class " (i/class-name-of c) " cannot be cast to class java.lang.Character"))))

(defn in-kind
  "the code point r answered in the kind of the argument c: a char for a char, an int for an int"
  [c r]
  (cond (char? c) (char r) (string? c) (str (char r)) :else r))

;; ── digits ───────────────────────────────────────────────────────────────────────────────────────────
;; the zero of every decimal-digit (Nd) block of the BMP the JDK reads: ASCII, Arabic-Indic, Extended
;; Arabic-Indic, NKo, Devanagari, Bengali, Gurmukhi, Gujarati, Oriya, Tamil, Telugu, Kannada, Malayalam, Thai,
;; Lao, Tibetan, Myanmar, Khmer, Mongolian, fullwidth
(def digit-zeros [48 1632 1776 1984 2406 2534 2662 2790 2918 3046 3174 3302 3430 3664 3792 3872 4160 6112 6160 65296])

(defn decimal-value
  "the value 0-9 of a decimal digit code point, else -1"
  [p]
  (if (and (>= p 48) (<= p 57))
    (- p 48)
    (if (< p 1632)
      -1
      (loop [k 1]
        (if (= k (count digit-zeros))
          -1
          (let [z (nth digit-zeros k)]
            (if (and (>= p z) (<= p (+ z 9))) (- p z) (recur (+ k 1)))))))))

(defn digit-value
  "Character.digit(cp, radix): the code point's value as a digit of `radix`, else -1 — a decimal digit of any
   Nd block, or a Latin letter (ASCII or fullwidth) for 10-35"
  [p radix]
  (let [d (let [v (decimal-value p)]
            (cond (>= v 0) v
                  (and (>= p 97) (<= p 122)) (- p 87)
                  (and (>= p 65) (<= p 90)) (- p 55)
                  (and (>= p 65345) (<= p 65370)) (- p 65335)
                  (and (>= p 65313) (<= p 65338)) (- p 65303)
                  :else -1))]
    (if (and (>= radix 2) (<= radix 36) (< d radix)) d -1)))

(defn digit
  "Character.digit(ch, radix)"
  [c radix]
  (digit-value (cp c) radix))

(defn forDigit
  "Character.forDigit(digit, radix): the char of the digit, or the null char when either is out of range"
  [d radix]
  (if (or (< radix 2) (> radix 36) (< d 0) (>= d radix))
    (char 0)
    (nth "0123456789abcdefghijklmnopqrstuvwxyz" d)))

(defn getNumericValue
  "Character.getNumericValue: a digit's value, a Latin letter's 10-35, else -1"
  [c]
  (digit-value (cp c) 36))

;; ── classification ───────────────────────────────────────────────────────────────────────────────────
(defn in-ranges?
  "is p within one of the [lo hi] pairs of the flat vector rs"
  [p rs]
  (loop [k 0]
    (cond (>= k (count rs)) false
          (and (>= p (nth rs k)) (<= p (nth rs (+ k 1)))) true
          :else (recur (+ k 2)))))

(def letter-ranges
  [65 90 97 122 170 170 181 181 186 186 192 214 216 246 248 705 710 721 736 740 748 748 750 750
   880 884 886 887 890 893 895 895 902 902 904 906 908 908 910 929 931 1013 1015 1153 1162 1327
   1329 1366 1369 1369 1376 1416 1488 1514 1519 1522 1568 1610 1646 1647 1649 1747 1749 1749 1765 1766
   1774 1775 1786 1788 1791 1791 2308 2361 2365 2365 2384 2384 2392 2401 2437 2489 2565 2617 2693 2745
   2821 2873 2949 3001 3077 3129 3205 3257 3333 3386 3585 3632 3634 3635 3648 3654 3713 3760 3762 3763
   4096 4138 4256 4351 4352 4680 7680 7957 7960 8188 8305 8305 8319 8319 8336 8348 8450 8450 8455 8455
   8458 8467 8469 8469 8473 8477 8484 8484 8486 8486 8488 8488 8490 8493 8495 8505 11264 11492
   12353 12438 12445 12447 12449 12538 12540 12543 12549 12591 12593 12686 13312 19903 19968 40959
   40960 42124 44032 55203 63744 64255 65313 65338 65345 65370 65382 65500 131072 201546])

(def whitespace-ranges [9 13 28 32 5760 5760 8192 8198 8200 8202 8232 8233 8287 8287 12288 12288])
(def space-ranges [32 32 160 160 5760 5760 8192 8202 8232 8233 8239 8239 8287 8287 12288 12288])

(defn letter-cp? [p] (in-ranges? p letter-ranges))
(defn digit-cp? [p] (>= (decimal-value p) 0))
(defn whitespace-cp? [p] (in-ranges? p whitespace-ranges))

(defn isLetter [c] (letter-cp? (cp c)))
(defn isDigit [c] (digit-cp? (cp c)))
(defn isLetterOrDigit [c] (let [p (cp c)] (or (letter-cp? p) (digit-cp? p))))
(defn isAlphabetic [c] (letter-cp? (cp c)))
(defn isWhitespace [c] (whitespace-cp? (cp c)))
(defn isSpaceChar [c] (in-ranges? (cp c) space-ranges))
(defn isISOControl [c] (let [p (cp c)] (or (<= p 31) (and (>= p 127) (<= p 159)))))
(defn isHighSurrogate [c] (let [p (cp c)] (and (>= p 55296) (<= p 56319))))
(defn isLowSurrogate [c] (let [p (cp c)] (and (>= p 56320) (<= p 57343))))
(defn isSurrogate [c] (let [p (cp c)] (and (>= p 55296) (<= p 57343))))
(defn isSupplementaryCodePoint [p] (and (>= p 65536) (<= p 1114111)))
(defn isBmpCodePoint [p] (and (>= p 0) (< p 65536)))
(defn isValidCodePoint [p] (and (>= p 0) (<= p 1114111)))
(defn charCount [p] (if (>= p 65536) 2 1))
(defn isJavaIdentifierStart [c] (let [p (cp c)] (or (letter-cp? p) (= p 36) (= p 95))))
(defn isJavaIdentifierPart [c] (let [p (cp c)] (or (letter-cp? p) (digit-cp? p) (= p 36) (= p 95))))

;; ── case ─────────────────────────────────────────────────────────────────────────────────────────────
(defn pair-upper
  "in a block of alternating case pairs starting at `start` (the upper of each pair first when up-first),
   the upper of p"
  [p start up-first]
  (let [odd (= (rem (- p start) 2) 1)]
    (if (= odd up-first) (- p 1) p)))

(defn upper-cp
  "Character.toUpperCase of the code point p"
  [p]
  (cond (and (>= p 97) (<= p 122)) (- p 32)
        (< p 181) p
        (= p 181) 924
        (and (>= p 224) (<= p 254) (not= p 247)) (- p 32)
        (= p 255) 376
        (< p 256) p
        (= p 305) 73
        (= p 383) 83
        (and (>= p 256) (<= p 311) (not= p 304)) (pair-upper p 256 true)
        (and (>= p 313) (<= p 328)) (pair-upper p 313 true)
        (and (>= p 330) (<= p 375)) (pair-upper p 330 true)
        (and (>= p 377) (<= p 382)) (pair-upper p 377 true)
        (and (>= p 945) (<= p 969) (not= p 962)) (- p 32)
        (= p 962) 931
        (= p 940) 902
        (and (>= p 941) (<= p 943)) (- p 37)
        (= p 972) 908
        (and (>= p 973) (<= p 974)) (- p 63)
        (and (>= p 1072) (<= p 1103)) (- p 32)
        (and (>= p 1104) (<= p 1119)) (- p 80)
        (and (>= p 1120) (<= p 1153)) (pair-upper p 1120 true)
        (and (>= p 1162) (<= p 1215)) (pair-upper p 1162 true)
        (and (>= p 1232) (<= p 1327)) (pair-upper p 1232 true)
        (and (>= p 1377) (<= p 1414)) (- p 48)
        (and (>= p 65345) (<= p 65370)) (- p 32)
        :else p))

(defn lower-cp
  "Character.toLowerCase of the code point p"
  [p]
  (cond (and (>= p 65) (<= p 90)) (+ p 32)
        (< p 192) p
        (and (>= p 192) (<= p 222) (not= p 215)) (+ p 32)
        (< p 256) p
        (= p 304) 105
        (= p 376) 255
        (and (>= p 256) (<= p 311)) (if (= (upper-cp p) p) (+ p 1) p)
        (and (>= p 313) (<= p 328)) (if (= (upper-cp p) p) (+ p 1) p)
        (and (>= p 330) (<= p 375)) (if (= (upper-cp p) p) (+ p 1) p)
        (and (>= p 377) (<= p 382)) (if (= (upper-cp p) p) (+ p 1) p)
        (and (>= p 913) (<= p 937) (not= p 930)) (+ p 32)
        (= p 902) 940
        (and (>= p 904) (<= p 906)) (+ p 37)
        (= p 908) 972
        (and (>= p 910) (<= p 911)) (+ p 63)
        (and (>= p 1040) (<= p 1071)) (+ p 32)
        (and (>= p 1024) (<= p 1039)) (+ p 80)
        (and (>= p 1120) (<= p 1153)) (if (= (upper-cp p) p) (+ p 1) p)
        (and (>= p 1162) (<= p 1215)) (if (= (upper-cp p) p) (+ p 1) p)
        (and (>= p 1232) (<= p 1327)) (if (= (upper-cp p) p) (+ p 1) p)
        (and (>= p 1329) (<= p 1366)) (+ p 48)
        (and (>= p 65313) (<= p 65338)) (+ p 32)
        :else p))

(defn upper-case-cp? [p] (not= (lower-cp p) p))
(defn lower-case-cp? [p] (or (not= (upper-cp p) p) (= p 223) (= p 312) (= p 170) (= p 186)))

(defn toUpperCase [c] (in-kind c (upper-cp (cp c))))
(defn toLowerCase [c] (in-kind c (lower-cp (cp c))))
(defn toTitleCase [c] (in-kind c (upper-cp (cp c))))
(defn isUpperCase [c] (upper-case-cp? (cp c)))
(defn isLowerCase [c] (lower-case-cp? (cp c)))
(defn isTitleCase [c] false)

;; ── values ───────────────────────────────────────────────────────────────────────────────────────────
(defn valueOf [c] c)
(defn toString [c] (if (number? c) (str (char c)) (str c)))
(defn hashCode [c] (cp c))
(defn compare-chars [a b] (- (cp a) (cp b)))
(defn compare [a b] (compare-chars a b))
(defn reverseBytes [c] (let [p (cp c)] (in-kind c (+ (* (rem p 256) 256) (quot p 256)))))
(defn toChars
  "Character.toChars(cp): its UTF-16 chars"
  [p]
  (char-array                                                         ;; a char[] (UP1 finish unit 7)
    (if (< p 65536)
      [(char p)]
      (let [v (- p 65536)] [(char (+ 55296 (quot v 1024))) (char (+ 56320 (rem v 1024)))]))))
(defn codePointAt
  "Character.codePointAt(seq, index): the code point at a UTF-16 index of a string"
  [s k]
  ;; K6: a CharSequence a program defines (instaparse.gll's Segment, a deftype over CharSequence) answers through its
  ;; own toString, as the JDK's codePointAt reads any CharSequence by charAt; MEASURED before: "No matching field found:
  ;; toCharArray for class instaparse.gll.Segment"
  (let [s (if (and (not (string? s)) (i/instance-of? "java.lang.CharSequence" s)) (str (i/invoke s "toString")) s)
        units (i/invoke s "toCharArray")]
    (int (nth units k))))
(defn getType
  "Character.getType: the general category's JDK constant, for the classes the tables know"
  [c]
  (let [p (cp c)]
    (cond (digit-cp? p) 9
          (upper-case-cp? p) 1
          (lower-case-cp? p) 2
          (letter-cp? p) 5
          (in-ranges? p space-ranges) 12
          (isISOControl p) 15
          :else 0)))

(i/register-class! "java.lang.Character"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable" "java.lang.Comparable"]
   :ctor (fn [c] c)
   :methods {"charValue" (fn [this] this)
             "compareTo" (fn [this o] (compare-chars this o))
             "equals"    (fn [this o] (= this o))
             "hashCode"  (fn [this] (hashCode this))
             "toString"  (fn [this] (toString this))}})

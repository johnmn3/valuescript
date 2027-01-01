(ns java.nio.charset.Charset
  "java.nio.charset.Charset — named charsets, and THE codec every byte<->text door of the shims shares: java.io's
   readers and writers, java.net's URL codec and URI, java.lang.String's getBytes and byte constructors (UP1 A6b;
   test/up1-conformance/A6-CONTRACT.md). Text is a VS string (UTF-8); bytes inside the codec are a VS byte string
   (vs/docs/abi.md, Bytes: one character per byte). Decoding follows the JDK's decoders with REPLACE: every
   malformed unit is one U+FFFD, sized as the JDK sizes it (sun.nio.cs.UTF_8 malformedN); encoding replaces an
   unmappable character with the charset's replacement, `?` for the byte charsets. The default charset is UTF-8.

   Charsets: UTF-8, US-ASCII, ISO-8859-1, windows-1252, UTF-16 (BOM), UTF-16BE, UTF-16LE, UTF-32, UTF-32BE, UTF-32LE
   here; Shift_JIS, EUC-JP and ISO-2022-JP in java.nio.charset.cjk (ASCII, JIS X 0201 katakana, the JIS X 0208 kana
   rows — a kanji is unmappable there, a documented gap).

   THE CODEC API (stable; other packets call these by name):
     (-canonical cs exc)          the canonical name of `cs` — a Charset, a name (any alias, any case), or nil for
                                  UTF-8; an unsupported or illegal name throws the class `exc` names
                                  (\"java.io.UnsupportedEncodingException\" for String / reader / URLEncoder doors,
                                  \"java.nio.charset.UnsupportedCharsetException\" for Charset/forName's)
     (-encode cname text)         the bytes of the string `text` in the canonical charset `cname`: a byte string
     (-decode cname bs)           the text of the bytes `bs` (a byte string or a byte[]), malformed input replaced
     (-decode-part cname bs eof?) [text consumed]: streaming decode; unless `eof?`, an incomplete character at the
                                  end is left unconsumed for the next bytes
     (-byte-array bs)             a byte string as the byte[] a Java method answers: a byte array of signed numbers
     (-byte-string x)             a byte[] (a vector or seqable of numbers) or a byte string as a byte string
     (-code-points s) · (-from-code-points cps)   a string's code points, and back" {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as s]
            [java.nio.charset.UnsupportedCharsetException]
            [java.nio.charset.IllegalCharsetNameException]
            [java.nio.charset.arraybytes :as ab]
            [java.nio.charset.cjk :as cjk]))

;; ── names ────────────────────────────────────────────────────────────────────────────────────────────────
;; canonical name -> [aliases… (lower case)] ; the JDK's alias sets for the charsets served here
(def -names
  {"UTF-8"        ["utf-8" "utf8" "unicode-1-1-utf-8"]
   "US-ASCII"     ["us-ascii" "ascii" "iso-ir-6" "ansi_x3.4-1986" "iso_646.irv:1991" "ansi_x3.4-1968"
                   "iso_646.irv:1983" "csascii" "iso646-us" "us" "ibm367" "cp367" "646" "default" "ascii7"]
   "ISO-8859-1"   ["iso-8859-1" "iso8859_1" "iso-ir-100" "iso_8859-1" "latin1" "l1" "ibm819" "cp819"
                   "csisolatin1" "819" "ibm-819" "iso8859-1" "iso_8859-1:1987" "iso_8859_1" "8859_1"]
   "windows-1252" ["windows-1252" "cp1252" "cp5348" "ibm-1252" "ibm1252"]
   "UTF-16"       ["utf-16" "utf_16" "utf16" "unicode" "unicodebig"]
   "UTF-16BE"     ["utf-16be" "utf_16be" "iso-10646-ucs-2" "x-utf-16be" "unicodebigunmarked"]
   "UTF-16LE"     ["utf-16le" "utf_16le" "x-utf-16le" "unicodelittleunmarked"]
   "UTF-32"       ["utf-32" "utf_32" "utf32"]
   "UTF-32BE"     ["utf-32be" "utf_32be" "x-utf-32be"]
   "UTF-32LE"     ["utf-32le" "utf_32le" "x-utf-32le"]
   "Shift_JIS"    ["shift_jis" "sjis" "shift-jis" "ms_kanji" "x-sjis" "csshiftjis"]
   "EUC-JP"       ["euc-jp" "eucjis" "x-euc-jp" "euc_jp" "eucjp" "x-eucjp" "cseucpkdfmtjapanese"
                   "extended_unix_code_packed_format_for_japanese"]
   "ISO-2022-JP"  ["iso-2022-jp" "jis" "iso2022jp" "jis_encoding" "csjisencoding" "csiso2022jp"]})

(def -by-alias
  (reduce (fn [m e] (reduce (fn [m a] (assoc m a (first e))) m (second e))) {} -names))

;; the historical names InputStreamReader / OutputStreamWriter .getEncoding answer
(def -historical
  {"UTF-8" "UTF8" "US-ASCII" "ASCII" "ISO-8859-1" "ISO8859_1" "windows-1252" "Cp1252" "UTF-16" "UTF-16"
   "UTF-16BE" "UnicodeBigUnmarked" "UTF-16LE" "UnicodeLittleUnmarked" "UTF-32" "UTF_32" "UTF-32BE" "UTF_32BE"
   "UTF-32LE" "UTF_32LE" "Shift_JIS" "SJIS" "EUC-JP" "EUC_JP" "ISO-2022-JP" "ISO2022JP"})

(defn- legal-name-char? [b first?]
  (or (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122)) (and (>= b 48) (<= b 57))
      (and (not first?) (or (= b 45) (= b 43) (= b 58) (= b 95) (= b 46)))))

(defn -legal-name?
  "Charset.checkName: a letter or digit, then letters, digits and - + : _ ."
  [nm]
  (and (string? nm) (> (count nm) 0)
       (loop [k 0]
         (cond (= k (count nm)) true
               (legal-name-char? (.charCodeAt nm k) (= k 0)) (recur (inc k))
               :else false))))

(defn -lookup
  "the canonical name of the charset named `nm` (any case), nil when it is not supported here; an illegal name
   throws java.nio.charset.IllegalCharsetNameException"
  [nm]
  (if (-legal-name? nm)
    (get -by-alias (s/lower-case nm))
    (i/throw! "java.nio.charset.IllegalCharsetNameException" (str nm))))

(defn -canonical
  "the canonical name of `cs` — a Charset or a name — for an encoding door whose refusal is `exc` (the JDK's:
   java.io.UnsupportedEncodingException for a String name at String.getBytes / InputStreamReader / URLEncoder,
   UnsupportedCharsetException at Charset/forName); nil names UTF-8 (the default charset)"
  [cs exc]
  (cond
    (nil? cs) "UTF-8"
    (and (string? cs) (contains? -names cs)) cs   ;; a canonical name is legal and its own: no check a character, no alias
    (and (map? cs) (= "java.nio.charset.Charset" (get cs :vs-type))) (get cs :name)
    :else (let [c (try (-lookup cs)
                       (catch :default e
                         (if (= exc "java.nio.charset.UnsupportedCharsetException") (throw e) nil)))]
            (if (nil? c) (i/throw! exc (str cs)) c))))

;; ── bytes and code points ────────────────────────────────────────────────────────────────────────────────
(defn -byte-string
  "`x` as a byte string: a string is itself; a seqable of numbers (a vector, an array) is the low byte of each"
  [x]
  (cond (string? x) x
        (nil? x) (i/throw! "java.lang.NullPointerException" "byte array is null")
        (bytes? x) (ab/-array-bytes x 0 (alength x))
        :else (apply bytes (map byte x))))

(defn -byte-array
  "the byte[] value a Java method answers for the byte string `bs` (InputStream.readAllBytes / readNBytes,
   ByteArrayOutputStream.toByteArray, Files/readAllBytes, String.getBytes): a byte array (`bytes?`, class \"[B\" — the
   ruling of 2026-10-07, UP1 finish unit 7: a Java array is a type of its own; a vector before) of the
   signed byte values, -128..127, so `(vec bytes)` reads the JVM's numbers. The shims' byte[] arguments may be such an
   array, any seqable of numbers, or a byte string (-byte-string)."
  [bs]
  ;; one builder of the string's length, filled in order and marked a byte array: no vector and no seq of the bytes. Read
  ;; 4,096 bytes a piece, since an index past that is a box
  (let [n (count bs) a (vs.core/rt-acc-sized n)]
    (loop [k 0]
      (if (< k n)
        (let [e (min n (+ k 4096)) p (if (= n (- e k)) bs (subs bs k e)) m (- e k)]
          (loop [i 0]
            (when (< i m)
              (let [b (.charCodeAt p i)] (vs.core/rt-accpush a (if (> b 127) (- b 256) b)))
              (recur (+ i 1))))
          (recur e))
        (vs.core/rt-arr-kind! a 1)))))

(defn -code-points
  "the code points of the string `s`, a vector"
  [s]
  (mapv int (seq s)))

(defn -from-code-points
  "the string of the code points `cps` (a surrogate code point is U+FFFD)"
  [cps]
  (apply str (map (fn [c] (if (and (>= c 55296) (<= c 57343)) "�" (char c))) cps)))

(def -hex "0123456789ABCDEF")

;; ── UTF-8: the JDK decoder's malformed lengths (sun.nio.cs.UTF_8.Decoder decodeArrayLoop + malformedN) ───
(defn- cont? [b] (= 128 (bit-and b 192)))

(defn- utf8-unit
  "the unit of UTF-8 at byte `k` of `bs` (`n` bytes): its byte length when it is a character (> 0), minus its
   malformed length when it is malformed (< 0), 0 when it is an incomplete character that more input may finish
   (only when `eof?` is false)"
  [bs k n eof?]
  (let [b1 (.charCodeAt bs k)
        r  (- n k)]
    (cond
      (< b1 128) 1
      (and (>= b1 194) (<= b1 223))
        (cond (< r 2) (if eof? -1 0)
              (cont? (.charCodeAt bs (inc k))) 2
              :else -1)
      (and (>= b1 224) (<= b1 239))
        (if (< r 3)
          (let [b2 (if (> r 1) (.charCodeAt bs (inc k)) -1)]
            (cond (and (> r 1) (or (and (= b1 224) (= 128 (bit-and b2 224))) (not (cont? b2)))) -1
                  eof? (- r)
                  :else 0))
          (let [b2 (.charCodeAt bs (inc k)) b3 (.charCodeAt bs (+ k 2))]
            (cond (or (and (= b1 224) (= 128 (bit-and b2 224))) (not (cont? b2)) (not (cont? b3)))
                    (if (or (and (= b1 224) (= 128 (bit-and b2 224))) (not (cont? b2))) -1 -2)
                  (= 27 (bit-shift-right (bit-or (bit-shift-left (bit-and b1 15) 12)
                                                 (bit-shift-left (bit-and b2 63) 6)) 11)) -3   ;; a surrogate
                  :else 3)))
      (and (>= b1 240) (<= b1 247))
        (if (< r 4)
          (let [b2 (if (> r 1) (.charCodeAt bs (inc k)) -1)
                b3 (if (> r 2) (.charCodeAt bs (+ k 2)) -1)]
            (cond (> b1 244) -1
                  (and (> r 1) (or (and (= b1 240) (or (< b2 144) (> b2 191)))
                                   (and (= b1 244) (not= 128 (bit-and b2 240)))
                                   (not (cont? b2)))) -1
                  (and (> r 2) (not (cont? b3))) -2
                  eof? (- r)
                  :else 0))
          (let [b2 (.charCodeAt bs (inc k)) b3 (.charCodeAt bs (+ k 2)) b4 (.charCodeAt bs (+ k 3))
                uc (+ (* (bit-and b1 7) 262144) (* (bit-and b2 63) 4096) (* (bit-and b3 63) 64) (bit-and b4 63))]
            (if (or (not (cont? b2)) (not (cont? b3)) (not (cont? b4)) (< uc 65536) (> uc 1114111))
              (cond (or (> b1 244) (and (= b1 240) (or (< b2 144) (> b2 191)))
                        (and (= b1 244) (not= 128 (bit-and b2 240))) (not (cont? b2))) -1
                    (not (cont? b3)) -2
                    :else -3)
              4)))
      :else -1)))

(defn -utf8-decode-part
  "decodes the UTF-8 byte string `bs` from byte `k` with REPLACE: [text next] — `text` the characters, valid runs
   copied and each malformed unit one U+FFFD; `next` the byte where decoding stopped: (count bs), or, unless `eof?`,
   the start of an incomplete character at the end that the next bytes may finish"
  [bs k eof?]
  ;; the runtime's row finds where the text stops being valid (v = n: nowhere), so a valid text is itself, uncopied, and
  ;; utf8-unit is asked only at a stop: how long the malformed unit is, or that the character is incomplete
  (let [n (count bs) v (vs.core/rt-utf8-valid-end bs k)]
    (if (= v n)
      [(if (= k 0) bs (subs bs k n)) n]
      (loop [j v run k out []]
        (if (>= j n)
          [(apply str (if (< run j) (conj out (subs bs run j)) out)) n]
          (let [u (utf8-unit bs j n eof?)]
            (cond
              (> u 0) (recur (vs.core/rt-utf8-valid-end bs (+ j u)) run out)
              (= u 0) [(apply str (if (< run j) (conj out (subs bs run j)) out)) j]
              :else (recur (vs.core/rt-utf8-valid-end bs (- j u)) (- j u)
                           (conj (if (< run j) (conj out (subs bs run j)) out) "�")))))))))

;; ── UTF-16 / UTF-32 ──────────────────────────────────────────────────────────────────────────────────────
(defn- u16-bytes [u be?]
  (if be? (bytes (byte (bit-shift-right u 8)) (byte u)) (bytes (byte u) (byte (bit-shift-right u 8)))))

(defn- utf16-encode [s be? bom?]
  (apply bytes
         (concat (if bom? [(u16-bytes 65279 be?)] [])
                 (map (fn [c]
                        (if (< c 65536)
                          (u16-bytes c be?)
                          (let [v (- c 65536)]
                            (bytes (u16-bytes (+ 55296 (bit-shift-right v 10)) be?)
                                   (u16-bytes (+ 56320 (bit-and v 1023)) be?)))))
                      (-code-points s)))))

(defn- utf16-decode
  "UTF-16 with REPLACE; `mode` :be / :le, or :bom (UTF-16: a byte-order mark picks the order and is dropped,
   big-endian without one)"
  [bs mode eof?]
  (let [n (count bs)
        b (fn [k] (.charCodeAt bs k))
        [be? k0] (cond (and (= mode :bom) (>= n 2) (= 254 (b 0)) (= 255 (b 1))) [true 2]
                       (and (= mode :bom) (>= n 2) (= 255 (b 0)) (= 254 (b 1))) [false 2]
                       :else [(not= mode :le) 0])
        unit (fn [k] (if be? (+ (* 256 (b k)) (b (inc k))) (+ (b k) (* 256 (b (inc k))))))]
    (loop [k k0 out []]
      (cond
        (>= k n) [(-from-code-points out) n]
        (< (- n k) 2) (if eof? [(-from-code-points (conj out 65533)) n] [(-from-code-points out) k])
        :else
          (let [u (unit k)]
            (cond
              (and (>= u 55296) (<= u 56319))
                (cond (< (- n k) 4) (if eof? (recur n (conj out 65533)) [(-from-code-points out) k])
                      :else (let [v (unit (+ k 2))]
                              (if (and (>= v 56320) (<= v 57343))
                                (recur (+ k 4) (conj out (+ 65536 (* 1024 (- u 55296)) (- v 56320))))
                                (recur (+ k 4) (conj out 65533)))))
              (and (>= u 56320) (<= u 57343)) (recur (+ k 2) (conj out 65533))
              :else (recur (+ k 2) (conj out u))))))))

(defn- utf32-decode [bs mode eof?]
  (let [n (count bs)
        b (fn [k] (.charCodeAt bs k))
        [be? k0] (cond (and (= mode :bom) (>= n 4) (= 0 (b 0)) (= 0 (b 1)) (= 254 (b 2)) (= 255 (b 3))) [true 4]
                       (and (= mode :bom) (>= n 4) (= 255 (b 0)) (= 254 (b 1)) (= 0 (b 2)) (= 0 (b 3))) [false 4]
                       :else [(not= mode :le) 0])]
    (loop [k k0 out []]
      (cond
        (>= k n) [(-from-code-points out) n]
        (< (- n k) 4) (if eof? [(-from-code-points (conj out 65533)) n] [(-from-code-points out) k])
        :else (let [c (if be?
                        (+ (* 16777216 (b k)) (* 65536 (b (inc k))) (* 256 (b (+ k 2))) (b (+ k 3)))
                        (+ (b k) (* 256 (b (inc k))) (* 65536 (b (+ k 2))) (* 16777216 (b (+ k 3)))))]
                (recur (+ k 4) (conj out (if (or (> c 1114111) (and (>= c 55296) (<= c 57343))) 65533 c))))))))

(defn- utf32-encode [s be?]
  (apply bytes (map (fn [c] (let [q [(bit-and (bit-shift-right c 24) 255) (bit-and (bit-shift-right c 16) 255)
                                     (bit-and (bit-shift-right c 8) 255) (bit-and c 255)]]
                              (apply bytes (map byte (if be? q (reverse q))))))
                    (-code-points s))))

;; ── single-byte charsets ─────────────────────────────────────────────────────────────────────────────────
;; windows-1252's 0x80-0x9F (0 = unmapped: decoded as U+FFFD)
(def -cp1252-hi
  [8364 0 8218 402 8222 8230 8224 8225 710 8240 352 8249 338 0 381 0
   0 8216 8217 8220 8221 8226 8211 8212 732 8482 353 8250 339 0 382 376])

(def -cp1252-rev
  (reduce (fn [m k] (let [c (nth -cp1252-hi k)] (if (= c 0) m (assoc m c (+ 128 k))))) {} (range 32)))

(defn- byte-decode [bs f]
  (-from-code-points (map (fn [k] (f (.charCodeAt bs k))) (range (count bs)))))

(defn- byte-encode [s f]
  (apply bytes (map (fn [c] (byte (let [b (f c)] (if (nil? b) 63 b)))) (-code-points s))))

;; ── the codec ────────────────────────────────────────────────────────────────────────────────────────────
(defn -encode
  "the bytes of the string `text` in the charset `cs` (a canonical name), a byte string"
  [cs text]
  (cond
    (= cs "UTF-8") text
    (= cs "US-ASCII") (byte-encode text (fn [c] (if (< c 128) c nil)))
    (= cs "ISO-8859-1") (byte-encode text (fn [c] (if (< c 256) c nil)))
    (= cs "windows-1252") (byte-encode text (fn [c] (if (or (< c 128) (and (>= c 160) (< c 256))) c (get -cp1252-rev c))))
    (= cs "UTF-16") (utf16-encode text true true)
    (= cs "UTF-16BE") (utf16-encode text true false)
    (= cs "UTF-16LE") (utf16-encode text false false)
    (or (= cs "UTF-32") (= cs "UTF-32BE")) (utf32-encode text true)
    (= cs "UTF-32LE") (utf32-encode text false)
    (= cs "Shift_JIS") (cjk/sjis-encode text)
    (= cs "EUC-JP") (cjk/eucjp-encode text)
    (= cs "ISO-2022-JP") (cjk/iso2022jp-encode text)
    :else (i/throw! "java.nio.charset.UnsupportedCharsetException" (str cs))))

(defn -decode-part
  "decodes the byte string `bs` in the charset `cs` (a canonical name) with REPLACE: [text consumed] — unless
   `eof?`, an incomplete character at the end is left unconsumed for the next bytes"
  [cs bs eof?]
  (cond
    (= cs "UTF-8") (-utf8-decode-part bs 0 eof?)
    (= cs "US-ASCII") [(byte-decode bs (fn [b] (if (< b 128) b 65533))) (count bs)]
    (= cs "ISO-8859-1") [(byte-decode bs (fn [b] b)) (count bs)]
    (= cs "windows-1252") [(byte-decode bs (fn [b] (if (or (< b 128) (>= b 160)) b
                                                       (let [c (nth -cp1252-hi (- b 128))] (if (= c 0) 65533 c)))))
                           (count bs)]
    (= cs "UTF-16") (utf16-decode bs :bom eof?)
    (= cs "UTF-16BE") (utf16-decode bs :be eof?)
    (= cs "UTF-16LE") (utf16-decode bs :le eof?)
    (= cs "UTF-32") (utf32-decode bs :bom eof?)
    (= cs "UTF-32BE") (utf32-decode bs :be eof?)
    (= cs "UTF-32LE") (utf32-decode bs :le eof?)
    (= cs "Shift_JIS") (cjk/sjis-decode bs eof?)
    (= cs "EUC-JP") (cjk/eucjp-decode bs eof?)
    (= cs "ISO-2022-JP") (cjk/iso2022jp-decode bs eof?)
    :else (i/throw! "java.nio.charset.UnsupportedCharsetException" (str cs))))

(defn -decode
  "the text of the byte string `bs` in the charset `cs` (a canonical name), malformed input replaced"
  [cs bs]
  (first (-decode-part cs (-byte-string bs) true)))

;; ── the class ────────────────────────────────────────────────────────────────────────────────────────────
(defn- charset [cname] (i/new-object "java.nio.charset.Charset" {:name cname}))

(defn forName
  "Charset/forName: the charset named `nm` (any alias, any case); unsupported -> UnsupportedCharsetException,
   illegal -> IllegalCharsetNameException"
  ([nm] (charset (-canonical nm "java.nio.charset.UnsupportedCharsetException")))
  ([nm fallback] (let [c (try (-lookup nm) (catch :default e nil))] (if (nil? c) fallback (charset c)))))

(defn defaultCharset [] (charset "UTF-8"))

(defn isSupported [nm] (not (nil? (-lookup nm))))

(defn availableCharsets []
  (into {} (map (fn [nm] [nm (charset nm)]) (keys -names))))

(i/register-class! "java.nio.charset.Charset"
  {:super "java.lang.Object" :interfaces ["java.lang.Comparable"]
   :methods {"name"         (fn [this] (get this :name))
             "displayName"  (fn ([this] (get this :name)) ([this locale] (get this :name)))
             "toString"     (fn [this] (get this :name))
             "aliases"      (fn [this] (set (get -names (get this :name))))
             "canEncode"    (fn [this] true)
             "isRegistered" (fn [this] true)
             "equals"       (fn [this o] (= this o))
             "compareTo"    (fn [this o] (compare (s/lower-case (get this :name)) (s/lower-case (get o :name))))}})

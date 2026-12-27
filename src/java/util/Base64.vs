(ns java.util.Base64
  "java.util.Base64 — RFC 4648 base64: getEncoder / getUrlEncoder / getMimeEncoder and their decoders. An Encoder's
   encode (byte[] -> byte[]), encodeToString (byte[] -> String) and withoutPadding; a Decoder's decode (byte[] or String
   -> byte[]). The basic and URL decoders refuse a character outside their alphabet, a misplaced pad or a dangling
   bit with java.lang.IllegalArgumentException, as the JDK's do; the MIME decoder skips characters outside the alphabet
   and its encoder breaks lines at 76 with CRLF. ring.util.codec's base64-encode / -decode, and so ring's cookie session
   store, call these. MEASURED before (2026-12-17, usermanager's record stream): java.util.Base64/getEncoder and
   getDecoder were named and no class file served them."
  {:vs/lang true}
  (:require [vs.interop :as i]))

(def -std "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
(def -url "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")

(defn- -u8 [x]
  (cond (nil? x) (i/throw! "java.lang.NullPointerException" "null input")
        (string? x) (mapv (fn [k] (bit-and (.charCodeAt x k) 255)) (range (count x)))
        :else (mapv (fn [b] (bit-and b 255)) (vec x))))

(defn- -hex2 [v] (let [h "0123456789abcdef" v (bit-and v 255)] (str (subs h (quot v 16) (inc (quot v 16))) (subs h (mod v 16) (inc (mod v 16))))))

(defn- -ba [xs] (byte-array (mapv (fn [b] (if (> b 127) (- b 256) b)) xs)))

(defn -encode-str
  "the base64 text of the bytes xs (0..255) in alphabet a, padded when pad?, CRLF every 76 characters when mime?"
  [xs a pad? mime?]
  (let [n (count xs)
        ch (fn [v] (subs a v (inc v)))
        s (loop [k 0 out []]
            (if (>= k n)
              (apply str out)
              (let [b0 (nth xs k)
                    b1 (if (< (+ k 1) n) (nth xs (+ k 1)) 0)
                    b2 (if (< (+ k 2) n) (nth xs (+ k 2)) 0)
                    m (- n k)
                    c0 (ch (bit-shift-right b0 2))
                    c1 (ch (bit-or (bit-shift-left (bit-and b0 3) 4) (bit-shift-right b1 4)))
                    c2 (if (> m 1) (ch (bit-or (bit-shift-left (bit-and b1 15) 2) (bit-shift-right b2 6))) (if pad? "=" ""))
                    c3 (if (> m 2) (ch (bit-and b2 63)) (if pad? "=" ""))]
                (recur (+ k 3) (conj out c0 c1 c2 c3)))))]
    (if (and mime? (> (count s) 76))
      (loop [k 0 out []]
        (if (>= k (count s))
          (apply str (butlast out))
          (recur (+ k 76) (conj out (subs s k (min (count s) (+ k 76))) "\r\n"))))
      s)))

(defn -decode-bytes
  "the bytes (0..255) the base64 text t (a string) names in alphabet a; mime? skips characters outside the alphabet"
  [t a mime?]
  (let [vals (loop [k 0 out [] pads 0]
               (if (>= k (count t))
                 [out pads]
                 (let [c (subs t k (inc k))
                       v (.indexOf a c)]
                   (cond (= c "=") (recur (inc k) out (inc pads))
                         (and (>= v 0) (= 0 pads)) (recur (inc k) (conj out v) pads)
                         mime? (recur (inc k) out pads)
                         :else (i/throw! "java.lang.IllegalArgumentException"
                                         (str "Illegal base64 character " (-hex2 (.charCodeAt t k))))))))
        [vs pads] vals
        n (count vs)
        r (mod n 4)]
    (when (or (= r 1) (> pads 2) (and (> pads 0) (not= 0 (mod (+ n pads) 4))))
      (i/throw! "java.lang.IllegalArgumentException" "Input byte array has incorrect ending byte"))
    (loop [k 0 out []]
      (if (>= k n)
        out
        (let [v0 (nth vs k)
              v1 (if (< (+ k 1) n) (nth vs (+ k 1)) 0)
              v2 (if (< (+ k 2) n) (nth vs (+ k 2)) 0)
              v3 (if (< (+ k 3) n) (nth vs (+ k 3)) 0)
              m (- n k)
              b0 (bit-and (bit-or (bit-shift-left v0 2) (bit-shift-right v1 4)) 255)
              b1 (bit-and (bit-or (bit-shift-left v1 4) (bit-shift-right v2 2)) 255)
              b2 (bit-and (bit-or (bit-shift-left v2 6) v3) 255)]
          (recur (+ k 4) (cond (>= m 4) (conj out b0 b1 b2)
                               (= m 3) (conj out b0 b1)
                               :else (conj out b0))))))))

(defn- -encoder [a pad? mime?] (i/new-object "java.util.Base64$Encoder" {:a a :pad pad? :mime mime?}))
(defn- -decoder [a mime?] (i/new-object "java.util.Base64$Decoder" {:a a :mime mime?}))

(defn- -enc [this x] (-encode-str (-u8 x) (get this :a) (get this :pad) (get this :mime)))

(i/register-class! "java.util.Base64" {:super "java.lang.Object" :interfaces []})
(i/register-class! "java.util.Base64$Encoder"
  {:super "java.lang.Object" :interfaces []
   :methods {"encode"         (fn [this x] (-ba (-u8 (-enc this x))))
             "encodeToString" (fn [this x] (-enc this x))
             "withoutPadding" (fn [this] (-encoder (get this :a) false (get this :mime)))}})
(i/register-class! "java.util.Base64$Decoder"
  {:super "java.lang.Object" :interfaces []
   :methods {"decode" (fn [this x]
                        (let [t (if (string? x) x (apply str (map (fn [b] (char (bit-and b 255))) (vec x))))]
                          (-ba (-decode-bytes t (get this :a) (get this :mime)))))}})

(defn getEncoder [] (-encoder -std true false))
(defn getUrlEncoder [] (-encoder -url true false))
(defn getMimeEncoder [] (-encoder -std true true))
(defn getDecoder [] (-decoder -std false))
(defn getUrlDecoder [] (-decoder -url false))
(defn getMimeDecoder [] (-decoder -std true))

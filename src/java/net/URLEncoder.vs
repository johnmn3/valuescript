(ns java.net.URLEncoder
  "java.net.URLEncoder — application/x-www-form-urlencoded encoding (UP1 A6b; the JDK's algorithm): a-z A-Z 0-9
   . - * _ stay, a space is +, and every run of other characters is converted to bytes in the charset AS ONE
   STRING (so UTF-16 writes its byte-order mark per run), each byte %XX in upper-case hex." {:vs/lang true}
  (:require [vs.interop :as i]
            [java.nio.charset.Charset :as cs]
            [java.io.UnsupportedEncodingException]))

(defn- plain? [c]
  (or (and (>= c 97) (<= c 122)) (and (>= c 65) (<= c 90)) (and (>= c 48) (<= c 57))
      (= c 32) (= c 45) (= c 95) (= c 46) (= c 42)))

(defn -percent
  "the byte string `bs` as %XX escapes"
  [bs]
  (apply str (map (fn [k] (let [b (.charCodeAt bs k) h (bit-shift-right b 4) l (bit-and b 15)]
                            (str "%" (subs cs/-hex h (inc h)) (subs cs/-hex l (inc l)))))
                  (range (.-length bs)))))

(defn- encode-in [s cname]
  (let [cps (cs/-code-points s) n (count cps)]
    (loop [k 0 out []]
      (if (>= k n)
        (apply str out)
        (let [c (nth cps k)]
          (if (plain? c)
            (recur (inc k) (conj out (if (= c 32) "+" (char c))))
            (let [e (loop [m k] (if (and (< m n) (not (plain? (nth cps m)))) (recur (inc m)) m))]
              (recur e (conj out (-percent (cs/-encode cname (cs/-from-code-points (subvec cps k e)))))))))))))

(defn encode
  "URLEncoder/encode: `s` encoded in the charset `enc` — a name (unsupported or illegal:
   java.io.UnsupportedEncodingException naming it) or a Charset; UTF-8 when absent"
  ([s] (encode-in s "UTF-8"))
  ([s enc]
   (if (nil? enc) (i/throw! "java.lang.NullPointerException" "charsetName"))
   (encode-in s (cs/-canonical enc "java.io.UnsupportedEncodingException"))))

(i/register-class! "java.net.URLEncoder" {:super "java.lang.Object" :interfaces []})

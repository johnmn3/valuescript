(ns java.net.URLDecoder
  "java.net.URLDecoder — application/x-www-form-urlencoded decoding (UP1 A6b; the JDK's algorithm): + is a space,
   and every run of consecutive %XY escapes is one byte sequence decoded in the charset (malformed bytes replaced);
   a bad escape is java.lang.IllegalArgumentException with the JDK's message."
  (:require [vs.interop :as i]
            [java.nio.charset.Charset :as cs]
            [java.io.UnsupportedEncodingException]))

(defn- digit16 [b]
  (cond (and (>= b 48) (<= b 57)) (- b 48)
        (and (>= b 65) (<= b 70)) (- b 55)
        (and (>= b 97) (<= b 102)) (- b 87)
        :else -1))

(defn- bad-hex [s k at]
  (i/throw! "java.lang.IllegalArgumentException"
            (str "URLDecoder: Illegal hex characters in escape (%) pattern - Error at index " at
                 " in: \"" (vs.core/byte-subs s k (+ k 2)) "\"")))

(defn- escape-byte
  "Integer.parseInt(s, k, k+2, 16) of the two bytes at `k`, as URLDecoder uses it"
  [s k]
  (let [c0 (.charCodeAt s k) c1 (.charCodeAt s (inc k))]
    (if (< c0 48)
      (cond (and (not= c0 45) (not= c0 43)) (bad-hex s k 0)
            (< (digit16 c1) 0) (bad-hex s k 1)
            (= c0 45) (if (= 0 (digit16 c1))
                        0
                        (i/throw! "java.lang.IllegalArgumentException"
                                  "URLDecoder: Illegal hex characters in escape (%) pattern - negative value"))
            :else (digit16 c1))
      (cond (< (digit16 c0) 0) (bad-hex s k 0)
            (< (digit16 c1) 0) (bad-hex s k 1)
            :else (+ (* 16 (digit16 c0)) (digit16 c1))))))

(defn- decode-in [s cname]
  (let [n (vs.core/byte-count s)]
    (loop [k 0 run 0 out []]
      (if (>= k n)
        (apply str (if (< run k) (conj out (vs.core/byte-subs s run k)) out))
        (let [b (.charCodeAt s k)
              out (if (and (< run k) (or (= b 43) (= b 37))) (conj out (vs.core/byte-subs s run k)) out)]
          (cond
            (= b 43) (recur (inc k) (inc k) (conj out " "))
            (= b 37) (let [[bs j] (loop [j k acc []]
                                    (if (and (< (+ j 2) n) (= 37 (.charCodeAt s j)))
                                      (recur (+ j 3) (conj acc (vs.core/byte (escape-byte s (inc j)))))
                                      [(apply bytes acc) j]))]
                       (if (and (< j n) (= 37 (.charCodeAt s j)))
                         (i/throw! "java.lang.IllegalArgumentException"
                                   "URLDecoder: Incomplete trailing escape (%) pattern"))
                       (recur j j (conj out (cs/-decode cname bs))))
            :else (recur (inc k) run out)))))))

(defn decode
  "URLDecoder/decode: `s` decoded in the charset `enc` — a name (empty, unsupported or illegal:
   java.io.UnsupportedEncodingException) or a Charset; UTF-8 when absent"
  ([s] (decode-in s "UTF-8"))
  ([s enc]
   (if (= enc "")
     (i/throw! "java.io.UnsupportedEncodingException" "URLDecoder: empty string enc parameter"))
   (decode-in s (cs/-canonical enc "java.io.UnsupportedEncodingException"))))

(i/register-class! "java.net.URLDecoder" {:super "java.lang.Object" :interfaces []})

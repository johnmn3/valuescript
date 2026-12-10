(ns vs.toolchain.text
  "vs.toolchain.text — the literal forms THE LINK's tools print in their logs: a string or a byte string quoted the way
   the chain's Python tools printed them (`'…'`, or `\"…\"` when the text holds a `'` and no `\"`; `\\\\`, the quote,
   `\\t` `\\n` `\\r` escaped, any other control byte as `\\xNN`; a byte string `b'…'` with every byte past 0x7e as
   `\\xNN` too), tuples `(a, b)` and lists `[x, y]`. A string is its bytes: a byte past 0x7e prints as itself
   (the names these tools print are ASCII)." {:vs/lang true}
  (:require [clojure.string :as str])
  (:refer-clojure :exclude [aset make-array]))

(def ^:private hex-digits "0123456789abcdef")

(defn- hex2 [c] (str (.slice hex-digits (quot c 16) (+ (quot c 16) 1)) (.slice hex-digits (rem c 16) (+ (rem c 16) 1))))

(defn- quoted [s bytes?]
  (let [n (.-length s)
        q (loop [i 0 sq false dq false]
            (if (< i n)
              (let [c (.charCodeAt s i)] (recur (+ i 1) (or sq (= c 39)) (or dq (= c 34))))
              (if (and sq (not dq)) 34 39)))
        out (make-array n)]
    (loop [i 0]
      (when (< i n)
        (let [c (.charCodeAt s i)]
          (aset out i (cond (= c 92) "\\\\"
                            (= c q) (if (= q 39) "\\'" "\\\"")
                            (= c 9) "\\t"
                            (= c 10) "\\n"
                            (= c 13) "\\r"
                            (or (< c 32) (= c 127) (and bytes? (> c 127))) (str "\\x" (hex2 c))
                            :else (.slice s i (+ i 1)))))
        (recur (+ i 1))))
    (let [qs (if (= q 39) "'" "\"")]
      (str (if bytes? "b" "") qs (str/join "" out) qs))))

(defn quote-str "a string as the Python tools printed it" [s] (quoted s false))

(defn quote-bytes "a byte string as the Python tools printed it" [s] (quoted s true))

(defn tuple "(a, b, …) of already printed items" [items] (str "(" (str/join ", " items) ")"))

(defn listing "[x, y, …] of already printed items" [items] (str "[" (str/join ", " items) "]"))

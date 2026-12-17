(ns js.globals
  "js.globals — JavaScript's global functions and values that belong to no object (CLJSJ; docs/cljs-compat/design.md
   §5): parseInt, parseFloat, isNaN, isFinite, encodeURIComponent, decodeURIComponent, encodeURI, decodeURI,
   undefined, NaN, Infinity, setTimeout, clearTimeout, setInterval, clearInterval, queueMicrotask, globalThis.

   A URI is encoded from the string's UTF-8 bytes (what JavaScript encodes) and decoded back to them; a malformed
   escape is the URIError JavaScript throws. Timers and microtasks run in vs.cljs's loop (vs.cljs/run-loop!)."
  (:require [vs.cljs :as j]))

(def -hex "0123456789ABCDEF")

(defn- unreserved?
  "a byte encodeURIComponent keeps: A-Z a-z 0-9 - _ . ! ~ * ' ( )"
  [c]
  (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (and (>= c 48) (<= c 57))
      (= c 45) (= c 95) (= c 46) (= c 33) (= c 126) (= c 42) (= c 39) (= c 40) (= c 41)))

(defn- reserved?
  "the bytes encodeURI also keeps: ; , / ? : @ & = + $ #"
  [c]
  (or (= c 59) (= c 44) (= c 47) (= c 63) (= c 58) (= c 64) (= c 38) (= c 61) (= c 43) (= c 36) (= c 35)))

(defn- encode [s keep?]
  (let [s (j/to-str s) n (vs.core/byte-count s)]
    (loop [k 0 from 0 out []]
      (if (>= k n)
        (apply str (conj out (vs.core/byte-subs s from n)))
        (let [c (.charCodeAt s k)]
          (if (keep? c)
            (recur (inc k) from out)
            (recur (inc k) (inc k) (conj out (vs.core/byte-subs s from k) "%" (subs -hex (quot c 16) (inc (quot c 16)))
                                         (subs -hex (rem c 16) (inc (rem c 16)))))))))))

(defn encode-uri-component [s] (encode s unreserved?))
(defn encode-uri [s] (encode s (fn [c] (or (unreserved? c) (reserved? c)))))

(defn- hexv [c]
  (cond (and (>= c 48) (<= c 57)) (- c 48) (and (>= c 97) (<= c 102)) (- c 87) (and (>= c 65) (<= c 70)) (- c 55) :else -1))

(defn- utf8-decode
  "the string of the bytes `bs` (a vector of 0..255) read as UTF-8; a malformed sequence is a URIError"
  [bs]
  (let [n (count bs)
        bad (fn [] (throw (j/js-error "js.URIError" "URI malformed")))
        cont (fn [k] (if (< k n) (let [b (nth bs k)] (if (= (bit-and b 192) 128) (bit-and b 63) (bad))) (bad)))]
    (loop [k 0 out []]
      (if (>= k n)
        (apply str out)
        (let [b (nth bs k)]
          (cond (< b 128) (recur (inc k) (conj out (char b)))
                (= (bit-and b 224) 192) (recur (+ k 2) (conj out (char (+ (* 64 (bit-and b 31)) (cont (inc k))))))
                (= (bit-and b 240) 224) (recur (+ k 3) (conj out (char (+ (* 4096 (bit-and b 15)) (* 64 (cont (inc k))) (cont (+ k 2))))))
                (= (bit-and b 248) 240) (recur (+ k 4) (conj out (char (+ (* 262144 (bit-and b 7)) (* 4096 (cont (inc k)))
                                                                         (* 64 (cont (+ k 2))) (cont (+ k 3))))))
                :else (bad)))))))

(defn- seq-len [b] (cond (< b 128) 1 (= (bit-and b 224) 192) 2 (= (bit-and b 240) 224) 3 (= (bit-and b 248) 240) 4 :else 1))

(defn- decode-keeping-reserved
  "decodeURI's run of escapes starting at offset k of s (bytes bs): each character decoded, except a reserved ASCII
   one, whose escape stays as written"
  [s k bs]
  (loop [i 0 out []]
    (if (>= i (count bs))
      (apply str out)
      (let [b (nth bs i) w (seq-len b)]
        (if (and (= w 1) (reserved? b))
          (recur (inc i) (conj out (vs.core/byte-subs s (+ k (* 3 i)) (+ k (* 3 i) 3))))
          (recur (+ i w) (conj out (utf8-decode (vec (take w (drop i bs)))))))))))

(defn- decode [s keep-reserved?]
  (let [s (j/to-str s) n (vs.core/byte-count s)]
    (loop [k 0 from 0 out []]
      (if (>= k n)
        (apply str (conj out (vs.core/byte-subs s from n)))
        (if (= (.charCodeAt s k) 37)
          ;; a run of %XX escapes: their bytes decoded together (a character's bytes span several)
          (let [run (loop [q k bs []]
                      (if (and (< (+ q 2) n) (= (.charCodeAt s q) 37))
                        (let [h (hexv (.charCodeAt s (inc q))) l (hexv (.charCodeAt s (+ q 2)))]
                          (if (or (< h 0) (< l 0)) (throw (j/js-error "js.URIError" "URI malformed")) (recur (+ q 3) (conj bs (+ (* 16 h) l)))))
                        (if (and (< q n) (= (.charCodeAt s q) 37)) (throw (j/js-error "js.URIError" "URI malformed")) [q bs])))
                q (nth run 0) bs (nth run 1)
                text (if keep-reserved? (decode-keeping-reserved s k bs) (utf8-decode bs))]
            (recur q q (conj out (vs.core/byte-subs s from k) text)))
          (recur (inc k) from out))))))

(defn decode-uri-component [s] (decode s false))
(defn decode-uri [s] (decode s true))

(defn is-nan [x] (j/nan? (j/to-number x)))
(defn is-finite [x] (let [v (j/to-number x)] (not (or (j/nan? v) (= v j/infinity) (= v (- 0 j/infinity))))))

(defn- arg [args k] (nth args k nil))

(j/register-global! "parseInt" (fn [& a] (j/parse-int (arg a 0) (arg a 1))))
(j/register-global! "parseFloat" (fn [& a] (j/parse-float (arg a 0))))
(j/register-global! "isNaN" (fn [& a] (is-nan (arg a 0))))
(j/register-global! "isFinite" (fn [& a] (is-finite (arg a 0))))
(j/register-global! "encodeURIComponent" (fn [& a] (encode-uri-component (if (nil? (first a)) "undefined" (arg a 0)))))
(j/register-global! "decodeURIComponent" (fn [& a] (decode-uri-component (arg a 0))))
(j/register-global! "encodeURI" (fn [& a] (encode-uri (arg a 0))))
(j/register-global! "decodeURI" (fn [& a] (decode-uri (arg a 0))))
(j/register-global! "undefined" nil)
(j/register-global! "NaN" j/nan-value)
(j/register-global! "Infinity" j/infinity)
(j/register-global! "setTimeout" (fn [& a] (j/set-timer! (arg a 0) (j/to-number (arg a 1)) false)))
(j/register-global! "setInterval" (fn [& a] (j/set-timer! (arg a 0) (j/to-number (arg a 1)) true)))
(j/register-global! "clearTimeout" (fn [& a] (j/clear-timer! (arg a 0))))
(j/register-global! "clearInterval" (fn [& a] (j/clear-timer! (arg a 0))))
(j/register-global! "queueMicrotask" (fn [& a] (j/queue-microtask! (arg a 0))))
(j/register-global! "globalThis" (j/make-box "js.Window" []))

(ns goog.string
  "goog.string — the Closure Library's string helpers CLJS libraries call (CLJSJ; docs/cljs-compat/design.md §5):
   isEmptyOrWhitespace, isEmptyString, isNumeric, splitLimit, trim, startsWith, endsWith, contains, htmlEscape,
   urlEncode, urlDecode, padNumber, caseInsensitiveCompare, regExpEscape, and format (goog.string.format's sprintf,
   served here too)." {:vs/lang true}
  (:require [vs.cljs :as j]
            [js.globals :as g]
            [js.Number :as num]))

(defn isEmptyOrWhitespace [s] (= "" (j/js-trim (j/to-str s) true true)))
(defn isEmptyString [s] (= "" s))
(defn isNumeric [s] (let [t (j/to-str s)] (and (> (count t) 0) (every? (fn [ch] (let [c (int ch)] (and (>= c 48) (<= c 57)))) t))))
(defn trim [s] (j/js-trim (j/to-str s) true true))
(defn startsWith [s p] (clojure.string/starts-with? s p))
(defn endsWith [s p] (clojure.string/ends-with? s p))
(defn contains [s p] (clojure.string/includes? s p))
(defn caseInsensitiveCompare [a b] (compare (clojure.string/lower-case a) (clojure.string/lower-case b)))
(defn urlEncode [s] (g/encode-uri-component s))
(defn urlDecode [s] (g/decode-uri-component (clojure.string/replace (j/to-str s) "+" " ")))
(defn htmlEscape [s]
  (-> (j/to-str s) (clojure.string/replace "&" "&amp;") (clojure.string/replace "<" "&lt;")
      (clojure.string/replace ">" "&gt;") (clojure.string/replace "\"" "&quot;") (clojure.string/replace "'" "&#39;")))
(defn regExpEscape [s]
  (apply str (map (fn [ch] (let [c (str ch)] (if (clojure.string/includes? "\\^$*+?.()|[]{}/-," c) (str "\\" c) c))) (j/to-str s))))
(defn padNumber [n w & [prec]]
  (let [s (if (nil? prec) (str (int n)) (num/to-fixed n prec))
        dot (clojure.string/index-of s ".")
        ilen (if (nil? dot) (count s) dot)]
    (str (apply str (repeat (- w ilen) "0")) s)))

(defn splitLimit
  "the parts of s between occurrences of sep, at most limit + 1 of them: the last holds the rest of s"
  [s sep limit]
  (loop [rest-s (j/to-str s) out [] k 0]
    (let [i (clojure.string/index-of rest-s sep)]
      (if (or (nil? i) (>= k limit))
        (j/array-of (conj out rest-s))
        (recur (subs rest-s (+ i (count sep))) (conj out (subs rest-s 0 i)) (inc k))))))

;; ── goog.string.format: %[flags][width][.precision]type — s d i u f, %% ───────────────────────────────────────────
(defn- pad-to [s width left? zero?]
  (if (>= (count s) width)
    s
    (let [fill (apply str (repeat (- width (count s)) (if (and zero? (not left?)) "0" " ")))]
      (cond left? (str s fill)
            (and zero? (or (clojure.string/starts-with? s "-") (clojure.string/starts-with? s "+")))
            (str (subs s 0 1) fill (subs s 1))
            :else (str fill s)))))

(defn- one [type flags width prec arg]
  (let [left? (clojure.string/includes? flags "-")
        zero? (clojure.string/includes? flags "0")
        plus? (clojure.string/includes? flags "+")
        space? (clojure.string/includes? flags " ")
        sign (fn [s v] (cond (and plus? (>= v 0)) (str "+" s) (and space? (>= v 0)) (str " " s) :else s))
        body (cond
               (= type "s") (let [t (j/to-str arg)] (if (nil? prec) t (subs t 0 (min prec (count t)))))
               (or (= type "d") (= type "i") (= type "u"))
               (let [v (j/to-number arg) v (if (j/nan? v) 0 (if (integer? v) v (long v)))] (sign (str (if (= type "u") (if (< v 0) (- 0 v) v) v)) v))
               (= type "f") (let [v (j/to-number arg)] (sign (num/to-fixed v (if (nil? prec) 6 prec)) v))
               :else (j/to-str arg))]
    (pad-to body width left? zero?)))

(defn format
  "goog.string.format(fmt, args…): fmt with each %[flags][width][.precision](s|d|i|u|f) replaced by the next argument
   and %% by %"
  [fmt & args]
  ;; fmt is walked by byte (.charCodeAt, .slice): every directive is ASCII, so (count (nth m 0)) is its byte length
  (let [fmt (j/to-str fmt) n (.-length fmt)]
    (loop [k 0 from 0 args args out []]
      (if (>= k n)
        (apply str (conj out (.slice fmt from n)))
        (if (= (.charCodeAt fmt k) 37)
          (if (and (< (inc k) n) (= (.charCodeAt fmt (inc k)) 37))
            (recur (+ k 2) (+ k 2) args (conj out (.slice fmt from k) "%"))
            (let [m (re-find #"^%([-+ 0]*)(\d*)(?:\.(\d+))?([sdiuf])" (.slice fmt k))]
              (if (nil? m)
                (recur (inc k) from args out)
                (recur (+ k (count (nth m 0))) (+ k (count (nth m 0))) (rest args)
                       (conj out (.slice fmt from k)
                             (one (nth m 4) (nth m 1) (if (= "" (nth m 2)) 0 (int (j/parse-int (nth m 2) 10)))
                                  (if (or (nil? (nth m 3)) (= "" (nth m 3))) nil (int (j/parse-int (nth m 3) 10)))
                                  (first args)))))))
          (recur (inc k) from args out))))))

(j/register-global! "goog.string.format" (fn [& a] (apply format a)))

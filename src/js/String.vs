(ns js.String
  "js.String — JavaScript's String and String.prototype (CLJSJ; docs/cljs-compat/design.md §5).

   A string here is the runtime's UTF-8 byte string: length, indexes and charCodeAt count and read BYTES, which equal
   JavaScript's UTF-16 units for ASCII text only (the runtime-wide deviation the design records). toUpperCase /
   toLowerCase map ASCII letters, as clojure.string's case fns. A RegExp argument (a CLJS literal or a RegExp box) is
   served by js.RegExp's positions."
  (:require [vs.cljs :as j]
            [js.RegExp :as rx]))

(defn- arg [args k] (nth args k nil))

(defn- int-arg
  "an index argument as JavaScript's ToIntegerOrInfinity reads it (missing -> `dflt`, NaN 0), as a long: truncated,
   the infinities and anything past ±(2^53 - 1) clamped there"
  [v dflt]
  (if (nil? v)
    dflt
    (let [n (if (number? v) v (j/to-number v))]
      (cond (j/nan? n) 0
            (> n 9007199254740991) 9007199254740991
            (< n -9007199254740991) -9007199254740991
            :else (long n)))))

(defn- clamp [k lo hi] (if (< k lo) lo (if (> k hi) hi k)))

(defn- rel-index
  "a slice-style index: negative counts from the end, clamped to [0, n]"
  [v n dflt]
  (let [k (int-arg v dflt)] (clamp (if (< k 0) (+ n k) k) 0 n)))

(defn index-of
  "the first byte offset of `search` in s at or after `from`, or -1"
  [s search from]
  (let [n (vs.core/byte-count s) from (clamp from 0 n)]
    (if (= search "")
      from
      (let [i (.indexOf (vs.core/byte-subs s from) search)] (if (< i 0) -1 (+ i from))))))

(defn last-index-of
  "the last byte offset of `search` in s at or before `from`, or -1"
  [s search from]
  (let [n (vs.core/byte-count s) from (clamp from 0 n)
        t (vs.core/byte-subs s 0 (min n (+ from (vs.core/byte-count search))))]
    (if (= search "") from (.lastIndexOf t search))))

(defn split-string
  "String.prototype.split by a string separator (nil: [s]; \"\": every character), at most `limit` items"
  [s sep limit]
  (let [items (cond (nil? sep) [s]
                    (= sep "") (vec (map (fn [ch] (str ch)) (seq s)))
                    :else (loop [at 0 out []]
                            (let [i (index-of s sep at)]
                              (if (< i 0) (conj out (vs.core/byte-subs s at)) (recur (+ i (vs.core/byte-count sep)) (conj out (vs.core/byte-subs s at i)))))))]
    (j/array-of (if (and (number? limit) (>= limit 0)) (take limit items) items))))

(defn replace-string
  "String.prototype.replace / replaceAll with a string pattern: the first occurrence (every one when `all?`)
   replaced by a replacer function's answer or a replacement string in JavaScript's $ grammar"
  [s pat rep all?]
  (let [ms (loop [at 0 out []]
             (let [i (index-of s pat at)]
               (if (or (< i 0) (and (not all?) (> (count out) 0)))
                 out
                 (recur (if (= pat "") (inc i) (+ i (vs.core/byte-count pat))) (conj out [i (+ i (vs.core/byte-count pat)) [pat]])))))
        ms (if (and (= pat "") (> (count ms) (inc (vs.core/byte-count s)))) (vec (take (inc (vs.core/byte-count s)) ms)) ms)]
    (rx/replace-matches s ms rep)))

(defn- pad [s target filler start?]
  (let [n (vs.core/byte-count s) filler (if (nil? filler) " " (j/to-str filler))]
    (if (or (>= n target) (= filler ""))
      s
      (let [need (- target n)
            fill (loop [acc ""] (if (>= (vs.core/byte-count acc) need) (vs.core/byte-subs acc 0 need) (recur (str acc filler))))]
        (if start? (str fill s) (str s fill))))))

(defn- repeat-str [s k]
  (when (or (< k 0) (>= k 9007199254740991))
    (j/throw-range-error! (str "Invalid count value: " (if (< k 0) k "Infinity"))))
  (apply str (repeat k s)))

(defn- code-point-at [s k]
  (let [n (vs.core/byte-count s)]
    (if (or (< k 0) (>= k n)) nil (int (first (seq (vs.core/byte-subs s k)))))))

(defn- from-char-codes [args]
  (apply str (map (fn [c] (let [c (j/to-number c)] (char (if (j/nan? c) 0 (int c))))) args)))

(def proto-methods
  {"charAt" (fn [s & a] (let [k (int-arg (arg a 0) 0)] (if (and (>= k 0) (< k (vs.core/byte-count s))) (vs.core/byte-subs s k (inc k)) "")))
   "charCodeAt" (fn [s & a] (let [k (int-arg (arg a 0) 0)] (if (and (>= k 0) (< k (vs.core/byte-count s))) (.charCodeAt s k) j/nan-value)))
   "codePointAt" (fn [s & a] (code-point-at s (int-arg (arg a 0) 0)))
   "at" (fn [s & a] (let [n (vs.core/byte-count s) k (int-arg (arg a 0) 0) k (if (< k 0) (+ n k) k)]
                      (if (and (>= k 0) (< k n)) (vs.core/byte-subs s k (inc k)) nil)))
   "indexOf" (fn [s & a] (index-of s (j/to-str (arg a 0)) (int-arg (arg a 1) 0)))
   "lastIndexOf" (fn [s & a] (last-index-of s (j/to-str (arg a 0)) (int-arg (arg a 1) (vs.core/byte-count s))))
   "includes" (fn [s & a] (>= (index-of s (j/to-str (arg a 0)) (int-arg (arg a 1) 0)) 0))
   "startsWith" (fn [s & a] (let [p (j/to-str (arg a 0)) k (clamp (int-arg (arg a 1) 0) 0 (vs.core/byte-count s))]
                              (.startsWith (vs.core/byte-subs s k) p)))
   "endsWith" (fn [s & a] (let [p (j/to-str (arg a 0)) e (clamp (int-arg (arg a 1) (vs.core/byte-count s)) 0 (vs.core/byte-count s))]
                            (clojure.string/ends-with? (vs.core/byte-subs s 0 e) p)))
   "slice" (fn [s & a] (let [n (vs.core/byte-count s) b (rel-index (arg a 0) n 0) e (rel-index (arg a 1) n n)]
                         (if (< b e) (vs.core/byte-subs s b e) "")))
   "substring" (fn [s & a] (let [n (vs.core/byte-count s) b (clamp (int-arg (arg a 0) 0) 0 n) e (clamp (int-arg (arg a 1) n) 0 n)]
                             (vs.core/byte-subs s (min b e) (max b e))))
   "substr" (fn [s & a] (let [n (vs.core/byte-count s) b (rel-index (arg a 0) n 0) len (clamp (int-arg (arg a 1) (- n b)) 0 (- n b))]
                          (vs.core/byte-subs s b (+ b len))))
   "toUpperCase" (fn [s] (clojure.string/upper-case s))
   "toLowerCase" (fn [s] (clojure.string/lower-case s))
   "toLocaleUpperCase" (fn [s & _] (clojure.string/upper-case s))
   "toLocaleLowerCase" (fn [s & _] (clojure.string/lower-case s))
   "trim" (fn [s] (j/js-trim s true true))
   "trimStart" (fn [s] (j/js-trim s true false))
   "trimEnd" (fn [s] (j/js-trim s false true))
   "trimLeft" (fn [s] (j/js-trim s true false))
   "trimRight" (fn [s] (j/js-trim s false true))
   "padStart" (fn [s & a] (pad s (int-arg (arg a 0) 0) (arg a 1) true))
   "padEnd" (fn [s & a] (pad s (int-arg (arg a 0) 0) (arg a 1) false))
   "repeat" (fn [s & a] (repeat-str s (int-arg (arg a 0) 0)))
   "concat" (fn [s & a] (apply str s (map (fn [x] (j/to-str x)) a)))
   "split" (fn [s & a] (let [sep (arg a 0) lim (arg a 1)]
                         (if (rx/regexp? sep) (rx/string-split s sep lim) (split-string s (if (nil? sep) nil (j/to-str sep)) lim))))
   "replace" (fn [s & a] (let [p (arg a 0) r (arg a 1)]
                           (if (rx/regexp? p) (rx/string-replace s p r false) (replace-string s (j/to-str p) r false))))
   "replaceAll" (fn [s & a] (let [p (arg a 0) r (arg a 1)]
                              (if (rx/regexp? p)
                                (if (rx/global? p) (rx/string-replace s p r true)
                                    (j/throw-type-error! "replaceAll must be called with a global RegExp"))
                                (replace-string s (j/to-str p) r true))))
   "match" (fn [s & a] (let [p (arg a 0)] (rx/string-match s (if (rx/regexp? p) p (rx/make (j/to-str p) "")))))
   "matchAll" (fn [s & a] (let [p (arg a 0)]
                            (j/array-of (map (fn [m] (rx/exec-result m)) (rx/matches (rx/engine-re p) s)))))
   "search" (fn [s & a] (let [p (arg a 0)] (rx/string-search s (if (rx/regexp? p) p (rx/make (j/to-str p) "")))))
   "localeCompare" (fn [s & a] (let [c (compare s (j/to-str (arg a 0)))] (cond (< c 0) -1 (> c 0) 1 :else 0)))
   "normalize" (fn [s & _] s)
   "toString" (fn [s] s)
   "valueOf" (fn [s] s)})

(j/register-class! "js.String"
  {:super "js.Object"
   :methods proto-methods
   :getters {"length" (fn [s] (vs.core/byte-count s))}})

(def ctor
  (j/register-global! "String"
    (j/make-ctor "js.String"
                 (fn [& args] (if (empty? args) "" (j/to-str (first args))))
                 (fn [& args] (if (empty? args) "" (let [x (first args)] (if (nil? x) "null" (j/to-str x)))))
                 [["fromCharCode" (fn [& codes] (from-char-codes codes))]
                  ["fromCodePoint" (fn [& cps] (from-char-codes cps))]])))

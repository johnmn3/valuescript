(ns vs.cljs.string
  "ClojureScript's clojure.string, for the CLJS dialect: the analyzer routes clojure.string/x of a ClojureScript
   namespace here (vs.analyzer/cljs-string-route; docs/cljs-compat/design.md §6). Where ClojureScript answers
   differently from the core, its answer: split reads its argument through str — ClojureScript's (.split (str s) re):
   secretary splits a number — and takes a string separator as JavaScript's split does; and the six names the core has
   no rows for: capitalize, reverse (here reverse-string), triml, trimr, trim-newline, re-quote-replacement. Every other
   name is the core's; replace is not routed here at all. No def here is named as a core fn: a vs. namespace's names
   are read by their tails at the link." {:vs/lang true}
  (:require [vs.cljs :as j]))

(defn blank? [s] (clojure.string/blank? s))
(defn ends-with? [s x] (clojure.string/ends-with? s x))
(defn starts-with? [s x] (clojure.string/starts-with? s x))
(defn includes? [s x] (clojure.string/includes? s x))
(defn escape [s cmap] (clojure.string/escape s cmap))
(defn lower-case [s] (clojure.string/lower-case s))
(defn upper-case [s] (clojure.string/upper-case s))
(defn trim [s] (clojure.string/trim s))
(defn split-lines [s] (clojure.string/split-lines s))
(defn replace-first [s match replacement] (clojure.string/replace-first s match replacement))
(defn index-of
  ([s value] (clojure.string/index-of s value))
  ([s value from] (clojure.string/index-of s value from)))
(defn last-index-of
  ([s value] (clojure.string/last-index-of s value))
  ([s value from] (clojure.string/last-index-of s value from)))
(defn join
  ([coll] (clojure.string/join coll))
  ([separator coll] (clojure.string/join separator coll)))

(defn- drop-trailing-empties
  "ClojureScript's discard-trailing-if-needed for limit 0: more than one part, the empty ones at the end dropped"
  [v]
  (if (> (count v) 1)
    (loop [v v] (if (and (> (count v) 0) (= "" (peek v))) (recur (pop v)) v))
    v))

(defn- split-at-string
  "s cut at each occurrence of the string `sep` (\"\": every character), at most `limit` parts when limit > 0"
  [s sep limit]
  (if (= sep "")
    (let [cs (vec (map str (seq s)))]
      (if (and (> limit 0) (> (count cs) limit))
        (conj (vec (take (dec limit) cs)) (apply str (drop (dec limit) cs)))
        cs))
    (loop [at 0 out []]
      (let [i (clojure.string/index-of s sep at)]
        (if (or (nil? i) (and (> limit 0) (= (count out) (dec limit))))
          (conj out (subs s at))
          (recur (+ i (count sep)) (conj out (subs s at i))))))))

(defn split
  "ClojureScript's split: s read through str, cut by a regex (the core's) or a string; limit < 1 all the parts, the
   empty ones at the end dropped when it is 0; limit n at most n parts"
  ([s re] (split s re 0))
  ([s re limit]
   (let [s (str s)
         parts (if (string? re)
                 (split-at-string s re limit)
                 (vec (if (> limit 0) (clojure.string/split s re limit) (clojure.string/split s re))))]
     (if (= limit 0) (drop-trailing-empties parts) parts))))

(defn capitalize
  "s with its first character upper-case and the rest lower-case"
  [s]
  (let [s (str s)]
    (if (< (count s) 2)
      (clojure.string/upper-case s)
      (str (clojure.string/upper-case (subs s 0 1)) (clojure.string/lower-case (subs s 1))))))

(defn reverse-string
  "s with its characters in reverse order — ClojureScript's clojure.string/reverse (the analyzer routes it here: a vs.
   def's name is read by its tail at the link, and `reverse` is the core's — MEASURED, a def named reverse here made
   every (reverse coll) of the program this string function)"
  [s]
  (apply str (into () (seq (str s)))))

(defn triml "s without its leading whitespace" [s] (j/js-trim (str s) true false))
(defn trimr "s without its trailing whitespace" [s] (j/js-trim (str s) false true))

(defn trim-newline
  "s without the newline and return characters at its end"
  [s]
  (loop [n (count s)]
    (if (= n 0)
      ""
      (let [ch (subs s (dec n) n)]
        (if (or (= ch "\n") (= ch "\r")) (recur (dec n)) (subs s 0 n))))))

(defn re-quote-replacement
  "`replacement` with each $ doubled: literal text for a replacement string"
  [replacement]
  (apply str (map (fn [ch] (if (= ch "$") "$$" ch)) (map str (seq (str replacement))))))

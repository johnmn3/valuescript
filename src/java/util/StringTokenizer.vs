(ns java.util.StringTokenizer
  "java.util.StringTokenizer — the JDK surface: a string split into tokens at any of a set of delimiter characters
   (default \" \\t\\n\\r\\f\"), the position in an atom. Constructors (str), (str delim), (str delim returnDelims);
   hasMoreTokens / hasMoreElements, nextToken (and nextToken with a new delimiter set, which stays), nextElement,
   countTokens. With returnDelims each delimiter is a token of its own. Past the last token nextToken / nextElement
   throw java.util.NoSuchElementException. MEASURED before (2026-12-18, a probe program on the program's core): `(StringTokenizer.
   \"a=1&b=2\" \"&\")` threw \"No matching ctor found for class java.util.StringTokenizer taking 2 args\" — ring-codec's
   form-decode-map reads a POST body through one (usermanager's POST /user/save)." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as cs]))

(defn -st [this] (deref (get this :state)))

(defn -delim? [d ch] (some? (cs/index-of d ch)))

(defn -ch [s p] (subs s p (+ p 1)))

;; the position of the next token's first character at or after pos (the delimiters skipped unless they are tokens)
(defn -skip [s d pos ret]
  (if ret
    pos
    (loop [p pos]
      (if (and (< p (count s)) (-delim? d (-ch s p))) (recur (+ p 1)) p))))

;; the end of the token that starts at pos
(defn -scan [s d pos ret]
  (if (and ret (< pos (count s)) (-delim? d (-ch s pos)))
    (+ pos 1)
    (loop [p pos]
      (if (and (< p (count s)) (not (-delim? d (-ch s p)))) (recur (+ p 1)) p))))

(defn -has? [this]
  (let [st (-st this)]
    (< (-skip (get st :s) (get st :delim) (get st :pos) (get st :ret)) (count (get st :s)))))

(defn -next [this]
  (let [st (-st this)
        s (get st :s) d (get st :delim) ret (get st :ret)
        start (-skip s d (get st :pos) ret)]
    (when (>= start (count s)) (i/throw! "java.util.NoSuchElementException" nil))
    (let [end (-scan s d start ret)]
      (swap! (get this :state) (fn [x] (assoc x :pos end)))
      (subs s start end))))

(defn -count [this]
  (let [st (-st this)
        s (get st :s) d (get st :delim) ret (get st :ret)]
    (loop [p (get st :pos) n 0]
      (let [start (-skip s d p ret)]
        (if (>= start (count s)) n (recur (-scan s d start ret) (+ n 1)))))))

(defn -new [s delim ret]
  (when (nil? s) (i/throw! "java.lang.NullPointerException" nil))
  (i/new-object "java.util.StringTokenizer" {:state (atom {:s (str s) :delim (str delim) :ret (boolean ret) :pos 0})}))

(i/register-class! "java.util.StringTokenizer"
  {:super "java.lang.Object"
   :interfaces ["java.util.Enumeration"]
   :ctor (fn
           ([s] (-new s " \t\n\r\f" false))
           ([s delim] (-new s delim false))
           ([s delim ret] (-new s delim ret)))
   :methods
   {"hasMoreTokens"   (fn [this] (-has? this))
    "hasMoreElements" (fn [this] (-has? this))
    "nextToken"       (fn ([this] (-next this))
                          ([this delim] (swap! (get this :state) (fn [x] (assoc x :delim (str delim)))) (-next this)))
    "nextElement"     (fn [this] (-next this))
    "countTokens"     (fn [this] (-count this))}})

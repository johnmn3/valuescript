(ns java.util.Properties
  "java.util.Properties — the JDK surface (UP1 A6c; A6-CONTRACT.md §4; clinj's small string map): a
   java.util.Hashtable of strings with defaults — getProperty (falling back to the defaults given to the
   constructor), setProperty, stringPropertyNames, propertyNames, and load / store in the .properties line format
   (comments # !, key=value, key:value, key value, \\-continued lines, the \\t \\n \\r \\f \\uXXXX escapes) over a
   Reader / Writer (any object answering read / write, e.g. A6b's StringReader / StringWriter) or a string.
   Named limit: store writes no date comment line (the JDK writes the current time, which no comparison can pin)." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as cs]
            [java.util.AbstractMap :as am]
            [java.util.Hashtable :as ht]
            [java.util.Enumeration :as en]))

(defn -get [this k]
  (let [v (am/-get this k)]
    (cond (string? v) v
          (nil? (i/field this :defaults)) nil
          :else (i/invoke (i/field this :defaults) "getProperty" k))))

(defn -names
  "every key with a string value, the defaults' first"
  [this]
  (let [own (filter (fn [e] (and (string? (first e)) (string? (second e)))) (am/-entries (am/-st this)))
        d   (i/field this :defaults)
        base (if (nil? d) [] (i/invoke d "stringPropertyNames"))]
    (vec (distinct (concat base (map first own))))))

;; clojure.string/triml is not served at this commit (RUN-TRIP clojure.string/triml; packet C3)
(defn -triml [s]
  (loop [k 0] (if (and (< k (count s)) (contains? #{" " "\t" "\f"} (subs s k (+ k 1)))) (recur (+ k 1)) (subs s k))))

(defn -hex4 [s] (reduce (fn [acc c] (+ (* acc 16) (cs/index-of "0123456789abcdef" (cs/lower-case c)))) 0 (map str s)))

(defn -unescape
  "the .properties escapes of s: \\t \\n \\r \\f, \\uXXXX, \\x the character x"
  [s]
  (loop [k 0 out ""]
    (if (>= k (count s))
      out
      (let [c (subs s k (+ k 1))]
        (if (and (= c "\\") (< (+ k 1) (count s)))
          (let [n (subs s (+ k 1) (+ k 2))]
            (cond (= n "t") (recur (+ k 2) (str out "\t"))
                  (= n "n") (recur (+ k 2) (str out "\n"))
                  (= n "r") (recur (+ k 2) (str out "\r"))
                  (= n "f") (recur (+ k 2) (str out "\f"))
                  (and (= n "u") (<= (+ k 6) (count s))) (recur (+ k 6) (str out (char (-hex4 (subs s (+ k 2) (+ k 6))))))
                  :else (recur (+ k 2) (str out n))))
          (recur (+ k 1) (str out c)))))))

(defn -logical-lines
  "the text's logical lines: blank and comment lines dropped, a line ending in an odd run of \\ joined to the next
   (its leading whitespace dropped)"
  [text]
  (let [raw (cs/split text #"\r\n|\n|\r" -1)]
    (loop [ls raw acc nil out []]
      (if (empty? ls)
        (if (nil? acc) out (conj out acc))
        (let [l0 (first ls)
              l  (if (nil? acc) (-triml l0) (str acc (-triml l0)))
              trailing (count (re-find #"\\+$" l))]
          (cond
            (and (nil? acc) (or (= l "") (cs/starts-with? l "#") (cs/starts-with? l "!"))) (recur (rest ls) nil out)
            (odd? trailing) (recur (rest ls) (subs l 0 (- (count l) 1)) out)
            :else (recur (rest ls) nil (conj out l))))))))

(defn -split-entry
  "[key value] of one logical line: the key ends at the first unescaped =, : or whitespace"
  [l]
  (let [n (count l)
        e (loop [k 0] (cond (>= k n) n
                            (= (subs l k (+ k 1)) "\\") (recur (+ k 2))
                            (contains? #{"=" ":" " " "\t" "\f"} (subs l k (+ k 1))) k
                            :else (recur (+ k 1))))
        rest0 (-triml (subs l (min e n)))
        rest1 (if (and (> (count rest0) 0) (contains? #{"=" ":"} (subs rest0 0 1))) (-triml (subs rest0 1)) rest0)]
    [(-unescape (subs l 0 (min e n))) (-unescape rest1)]))

(defn -read-all
  "the whole text of a Reader / InputStream shim (read until -1), or a string itself"
  [src]
  (if (string? src)
    src
    (loop [out ""]
      (let [c (i/invoke src "read")]
        (if (or (nil? c) (< c 0)) out (recur (str out (char c))))))))

(defn -load! [this src]
  (doseq [l (-logical-lines (-read-all src))]
    (let [kv (-split-entry l)] (am/-put! this (first kv) (second kv))))
  nil)

(defn -escape
  "Properties.saveConvert: \\ \t \n \r \f and = : # ! escaped; a space escaped in a key, and at a value's start"
  [s key?]
  (cs/join "" (map-indexed (fn [k c]
                     (cond (= c "\\") "\\\\" (= c "\t") "\\t" (= c "\n") "\\n" (= c "\r") "\\r" (= c "\f") "\\f"
                           (contains? #{"=" ":" "#" "!"} c) (str "\\" c)
                           (and (= c " ") (or key? (= k 0))) "\\ "
                           :else c))
                   (map str s))))

(defn -store! [this out comments]
  (let [text (str (if (nil? comments) "" (str "#" comments "\n"))
                  (cs/join "" (map (fn [e] (str (-escape (first e) true) "=" (-escape (second e) false) "\n"))
                                   (am/-entries (am/-st this)))))]
    (i/invoke out "write" text)
    nil))

(i/register-class! "java.util.Properties"
  {:super "java.util.Hashtable"
   :interfaces ["java.util.Map" "java.lang.Cloneable" "java.io.Serializable"]
   :ctor (fn
           ([] (am/-new "java.util.Properties" false nil))
           ([x] (if (number? x)
                  (am/-new "java.util.Properties" false nil)
                  (i/new-opaque "java.util.Properties" {:state (atom (am/-empty-state false nil)) :defaults x}))))
   :methods
   {"getProperty"         (fn ([this k] (-get this k))
                              ([this k default] (let [v (-get this k)] (if (nil? v) default v))))
    "setProperty"         (fn [this k v] ((get ht/-methods "put") this k v))
    "stringPropertyNames" (fn [this] (-names this))
    "propertyNames"       (fn [this] (en/-over (-names this)))
    "load"                (fn [this src] (-load! this src))
    "store"               (fn [this out comments] (-store! this out comments))}})

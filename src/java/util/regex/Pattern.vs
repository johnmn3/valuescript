(ns java.util.regex.Pattern
  "java.util.regex.Pattern — the JDK surface Clojure programs call (UP1 A6c; A6-CONTRACT.md §4), a thin adapter over
   ValueScript's own regex value and engine (packet C4 owns the engine; nothing here matches text itself).

   A Pattern IS a ValueScript regex value (#\"…\", re-pattern): Pattern/compile answers one, so re-find, re-seq,
   clojure.string/split and replace take it unchanged. compile checks the pattern at once, as the JDK does: a syntax
   the engine refuses (an unbalanced paren, an unclosed class, an inverted range, a bad repetition bound, a
   dangling quantifier, a bad escape) is a java.util.regex.PatternSyntaxException. Flags become the inline flag
   group the engine reads — (?i) (?m) (?s) (?x) (?d) (?u) (?U) — and LITERAL quotes the text; \\Q…\\E quoting is
   rewritten to escaped characters; pattern / flags / toString answer the text and flags as given.

   Named limits (C4's engine, verified at this commit): inline flags, lookaround, backreferences, named groups and
   \\p classes are refused by the engine when the pattern is first USED (re-find & co. throw
   \"re-pattern: <what> in <pattern>\"), so a flagged Pattern compiles here and works once the engine reads inline
   flags; core re-pattern quotes no \\Q…\\E (only compile rewrites it); a PatternSyntaxException's index is -1
   (the engine reports no position). Pattern methods called as (.matcher p s) dispatch only once
   vs.interop/class-name-of answers java.util.regex.Pattern for a regex value (A6d)." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as cs]
            [java.util.regex.Matcher :as m]
            [java.util.regex.PatternSyntaxException :as pse]
            [java.util.function.Predicate :as pred]))

(def UNIX_LINES 1)
(def CASE_INSENSITIVE 2)
(def COMMENTS 4)
(def MULTILINE 8)
(def LITERAL 16)
(def DOTALL 32)
(def UNICODE_CASE 64)
(def CANON_EQ 128)
(def UNICODE_CHARACTER_CLASS 256)

(def -all-flags 511)

(defn -hex
  "Integer.toHexString of a 32-bit int (a negative one as its two's complement)"
  [n]
  (let [u (if (neg? n) (+ n 4294967296) n)]
    (if (= u 0)
      "0"
      (loop [u u out ""]
        (if (= u 0) out (recur (quot u 16) (str (subs "0123456789abcdef" (mod u 16) (+ (mod u 16) 1)) out)))))))

(def -meta "\\.[]{}()*+?^$|")

(defn -escape-text
  "s with every regex metacharacter escaped, so the engine matches it literally"
  [s]
  (cs/join "" (map (fn [k] (let [c (subs s k (+ k 1))] (if (nil? (cs/index-of -meta c)) c (str "\\" c))))
                   (range (count s)))))

(defn -unquote
  "src with every \\Q…\\E section (to the end when unclosed) replaced by its text escaped"
  [src]
  (if (nil? (cs/index-of src "\\Q"))
    src
    (loop [k 0 out ""]
      (if (>= k (count src))
        out
        (let [c (subs src k (+ k 1))]
          (cond
            (and (= c "\\") (< (+ k 1) (count src)) (= (subs src (+ k 1) (+ k 2)) "Q"))
              (let [e (m/-index-of src "\\E" (+ k 2))
                    t (subs src (+ k 2) (if (nil? e) (count src) e))]
                (recur (if (nil? e) (count src) (+ e 2)) (str out (-escape-text t))))
            (= c "\\") (recur (+ k 2) (str out (subs src k (min (count src) (+ k 2)))))
            :else (recur (+ k 1) (str out c))))))))

(defn -inline
  "the inline flag letters of a flags int: i m s x d u U (CANON_EQ has none)"
  [f]
  (str (if (= 0 (bit-and f 2)) "" "i") (if (= 0 (bit-and f 8)) "" "m") (if (= 0 (bit-and f 32)) "" "s")
       (if (= 0 (bit-and f 4)) "" "x") (if (= 0 (bit-and f 1)) "" "d") (if (= 0 (bit-and f 64)) "" "u")
       (if (= 0 (bit-and f 256)) "" "U")))

(def -syntax-errors
  "the engine's refusals that are syntax errors, as the JDK describes them; its other refusals (backreference,
   lookaround, named group, inline flag, \\p property, non-ASCII class) are features it does not carry"
  {"unclosed class" "Unclosed character class"
   "trailing \\" "Unexpected internal error"
   "bad quantifier" "Dangling meta character"
   "repeat bound" "Illegal repetition range"
   "bad class range" "Illegal character range"
   "bad escape" "Illegal/unsupported escape sequence"})

(defn -paren-error [src]
  (let [opens (count (filter (fn [k] (= "(" (subs src k (+ k 1)))) (range (count src))))
        closes (count (filter (fn [k] (= ")" (subs src k (+ k 1)))) (range (count src))))]
    (if (> opens closes) "Unclosed group" "Unmatched closing ')'")))

(defn -check!
  "runs the engine once over \"\" so a syntax error surfaces now, as a PatternSyntaxException naming `given`"
  [re given]
  (try
    (re-find re "")
    re
    (catch :default e
      ;; the engine's refusal: a PatternSyntaxException whose message is "re-pattern: <what> in <src>" (UP1 A3; the
      ;; message string itself before)
      (if (and (string? (ex-message e)) (cs/starts-with? (ex-message e) "re-pattern: "))
        (let [e (ex-message e)
              what (subs e 12 (or (cs/index-of e " in ") (count e)))
              desc (if (= what "unbalanced paren") (-paren-error given) (get -syntax-errors what))]
          (if (nil? desc) re (throw (pse/-new desc given -1))))
        (throw e)))))

(defn compile
  "Pattern/compile: the regex of `regex` (a string), checked now; with flags, the engine's inline flag group
   (LITERAL: the text quoted)"
  ([regex] (compile regex 0))
  ([regex flags]
   (when (nil? regex) (i/throw! "java.lang.NullPointerException" nil))
   (when (not (= 0 (bit-and flags (bit-not -all-flags))))
     (i/throw! "java.lang.IllegalArgumentException" (str "Unknown flag 0x" (-hex flags))))
   (let [body  (if (= 0 (bit-and flags 16)) (-unquote regex) (-escape-text regex))
         flg   (-inline flags)
         src   (if (= flg "") body (str "(?" flg ")" body))
         re    (re-pattern src)]
     (when (or (not (= src regex)) (not (= flags 0)))
       (swap! m/-flagged assoc src {:pattern regex :flags flags}))
     (-check! re regex))))

(defn matches
  "Pattern/matches: does regex match the whole input"
  [regex input]
  (not (nil? (re-matches (compile regex) input))))

(defn quote
  "Pattern/quote: s as the JDK quotes it — \\Q s \\E, a \\E inside closed and reopened around an escaped \\\\E"
  [s]
  (if (nil? (cs/index-of s "\\E"))
    (str "\\Q" s "\\E")
    (loop [cur 0 out "\\Q"]
      (let [e (m/-index-of s "\\E" cur)]
        (if (nil? e)
          (str out (subs s cur) "\\E")
          (recur (+ e 2) (str out (subs s cur e) "\\E\\\\E\\Q")))))))

(i/register-class! "java.util.regex.Pattern"
  {:super "java.lang.Object"
   :interfaces ["java.io.Serializable"]
   :methods
   {"matcher"     (fn [this s] (m/-new this s))
    "split"       (fn ([this s] (vec (cs/split (str s) this))) ([this s limit] (vec (cs/split (str s) this limit))))
    "pattern"     (fn [this] (m/-pattern-text this))
    "toString"    (fn [this] (m/-pattern-text this))
    "flags"       (fn [this] (get (get (deref m/-flagged) (str this)) :flags 0))
    "asPredicate" (fn [this] (pred/-of (fn [s] (not (nil? (re-find this s))))))
    "asMatchPredicate" (fn [this] (pred/-of (fn [s] (not (nil? (re-matches this s))))))}})

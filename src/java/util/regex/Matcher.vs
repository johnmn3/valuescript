(ns java.util.regex.Matcher
  "java.util.regex.Matcher — the JDK surface Clojure programs call (UP1 A6c; A6-CONTRACT.md §4), a thin adapter over
   ValueScript's own regex engine (re-seq / re-matches / re-find / clojure.string/split / replace — the engine is
   packet C4's; nothing here matches text itself).

   A matcher is mutable: {:vs-type \"java.util.regex.Matcher\" :state <atom>} over a pattern (a ValueScript regex
   value: what #\"…\", re-pattern and Pattern/compile answer) and an input. find walks the engine's own matches
   left to right (re-seq's walk, which is Java's: after an empty match the search moves one character on); a
   match's position is read from clojure.string/split's parts over the same walk, so start / end are exact.
   matches / lookingAt are re-matches and an anchored re-find over the region; replaceAll / replaceFirst are
   clojure.string/replace (Java's $n and \\c replacement grammar is the engine's).

   Named limits: start(g) / end(g) of a group g > 0 are located by searching the group's text inside the match
   (exact unless that text occurs earlier in the match than where it was captured); named groups, lookaround and
   inline flags are the engine's refusals (C4); find(int) and a region match the region's text on its own, so ^
   and \\b see the region's edges (Java's default anchoring, opaque bounds)." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as cs]))

;; clojure.string/index-of from an index (the core row serves the 2-arity only at this commit)
(defn -index-of [s t from]
  (if (> from (count s))
    nil
    (let [r (cs/index-of (subs s from) t)] (if (nil? r) nil (+ from r)))))

;; ── the pattern's text ────────────────────────────────────────────────────────────────────────────────────────
(def -flagged
  "patterns Pattern/compile built with flags: the regex's source -> {:pattern <as given> :flags <int>}"
  (atom {}))

(defn -source [p] (str p))

(defn -pattern-text
  "Pattern.pattern(): the text the pattern was compiled from"
  [p]
  (let [e (get (deref -flagged) (-source p))]
    (if (nil? e) (-source p) (get e :pattern))))

(defn -group-count
  "the capturing groups of a regex's source: every ( that is not escaped, not in a class, and not (? — except
   a named group (?<name>"
  [p]
  (let [s (-source p) n (count s)]
    (loop [k 0 cls false g 0]
      (if (>= k n)
        g
        (let [c (subs s k (+ k 1))]
          (cond
            (= c "\\") (recur (+ k 2) cls g)
            cls (recur (+ k 1) (not (= c "]")) g)
            (= c "[") (recur (if (and (< (+ k 1) n) (= (subs s (+ k 1) (+ k 2)) "]")) (+ k 2) (+ k 1)) true g)
            (= c "(") (if (and (< (+ k 1) n) (= (subs s (+ k 1) (+ k 2)) "?"))
                        (let [named (and (< (+ k 3) n) (= (subs s (+ k 2) (+ k 3)) "<")
                                         (let [d (subs s (+ k 3) (+ k 4))] (and (not (= d "=")) (not (= d "!")))))]
                          (recur (+ k 1) false (if named (+ g 1) g)))
                        (recur (+ k 1) false (+ g 1)))
            :else (recur (+ k 1) false g)))))))

;; ── the engine's matches as positions ─────────────────────────────────────────────────────────────────────────
(defn -walk
  "every match of regex re in text sub, left to right, as [start end match] (match: the text, or [whole g1 …]);
   positions offset by base"
  [re sub base]
  (let [ms (re-seq re sub)]
    (if (nil? ms)
      []
      (let [ms    (vec ms)
            parts (cs/split sub re -1)
            n     (count ms)
            skip0 (< (count parts) (+ n 1))]
        (loop [k 0 pos 0 pi 0 out []]
          (if (>= k n)
            out
            (let [m     (nth ms k)
                  whole (if (string? m) m (first m))
                  z     (and skip0 (= k 0))
                  start (if z 0 (+ pos (count (nth parts pi))))
                  end   (+ start (count whole))]
              (recur (+ k 1) end (if z pi (+ pi 1)) (conj out [(+ base start) (+ base end) m])))))))))

(defn -st [this] (deref (get this :state)))

(defn -fresh
  "the state of a matcher over input s with its region the whole of s"
  [p s]
  {:pattern p :input s :from 0 :to (count s) :walk nil :next 0 :cur nil :append 0 :hit false
   :transparent false :anchoring true})

(defn -new
  "Pattern.matcher(input): a new matcher of regex p over the string s"
  [p s]
  (when (nil? s) (i/throw! "java.lang.NullPointerException" nil))
  (i/new-object "java.util.regex.Matcher" {:state (atom (-fresh p (str s)))}))

(defn -walk-of
  "the state's walk over its region (computed once)"
  [this]
  (let [st (-st this)]
    (if (nil? (get st :walk))
      (let [w (-walk (get st :pattern) (subs (get st :input) (get st :from) (get st :to)) (get st :from))]
        (swap! (get this :state) (fn [x] (assoc x :walk w)))
        w)
      (get st :walk))))

(defn -find! [this]
  (let [w  (-walk-of this)
        st (-st this)
        k  (get st :next)]
    (if (< k (count w))
      (do (reset! (get this :state) (assoc st :cur (nth w k) :next (+ k 1) :hit (= (second (nth w k)) (get st :to))))
          true)
      (do (reset! (get this :state) (assoc st :cur nil :next k :hit true))
          false))))

(defn -find-from! [this start]
  (let [st (-st this)
        s  (get st :input)]
    (when (or (< start 0) (> start (count s)))
      (i/throw! "java.lang.IndexOutOfBoundsException" "Illegal start index"))
    (reset! (get this :state)
            (assoc (-fresh (get st :pattern) s) :walk (-walk (get st :pattern) (subs s start) start)))
    (-find! this)))

(defn -whole [m] (if (string? m) m (first m)))

(defn -set-match!
  "records a match found at region start (matches / lookingAt): m the engine's answer, or nil for none"
  [this m]
  (let [st (-st this) from (get st :from)]
    (if (nil? m)
      (do (reset! (get this :state) (assoc st :cur nil :hit true)) false)
      (let [end (+ from (count (-whole m)))]
        (reset! (get this :state) (assoc st :cur [from end m] :hit (= end (get st :to))
                                         :next (count (-walk-of this))))
        true))))

(defn -cur [this]
  (let [c (get (-st this) :cur)]
    (when (nil? c) (i/throw! "java.lang.IllegalStateException" "No match found"))
    c))

(defn -check-group [this g]
  (let [n (-group-count (get (-st this) :pattern))]
    (when (or (not (integer? g)) (< g 0) (> g n))
      (i/throw! "java.lang.IndexOutOfBoundsException" (str "No group " g)))))

(defn -group-text [c g]
  (let [m (nth c 2)]
    (if (= g 0) (-whole m) (if (string? m) nil (nth m g nil)))))

(defn -group-start
  "the start of group g of the current match c: the group's text found inside the match, searched from the end
   of the group before it, else from that group's start, else from the match's start"
  [c g]
  (let [m (nth c 2)]
    (if (= g 0)
      (first c)
      (let [t (-group-text c g)]
        (if (nil? t)
          -1
          (let [whole (-whole m)
                prev  (loop [k (- g 1)]
                        (cond (< k 1) nil
                              (nil? (-group-text c k)) (recur (- k 1))
                              :else k))
                ps    (if (nil? prev) 0 (- (-group-start c prev) (first c)))
                pe    (if (nil? prev) 0 (+ ps (count (-group-text c prev))))
                at    (or (-index-of whole t pe) (-index-of whole t ps) (cs/index-of whole t) 0)]
            (+ (first c) at)))))))

(defn -start [this g]
  (let [c (get (-st this) :cur)]
    (when (nil? c) (i/throw! "java.lang.IllegalStateException" "No match available"))
    (-check-group this g)
    (-group-start c g)))

(defn -end [this g]
  (let [c (get (-st this) :cur)]
    (when (nil? c) (i/throw! "java.lang.IllegalStateException" "No match available"))
    (-check-group this g)
    (if (= g 0)
      (second c)
      (let [t (-group-text c g)] (if (nil? t) -1 (+ (-group-start c g) (count t)))))))

(defn -x-at-end?
  "is COMMENTS mode on at the end of the regex source s: its last standalone flag group naming x turns x on. Pattern/compile
   folds a COMMENTS flag into the source as (?x), so the source alone answers"
  [s]
  (let [gs (filter (fn [[_ on off]] (or (cs/includes? on "x") (and off (cs/includes? off "x"))))
                   (re-seq #"\(\?([a-zA-Z]*)(?:-([a-zA-Z]*))?\)" s))]
    (boolean (and (seq gs) (cs/includes? (nth (last gs) 1) "x")))))

(defn -anchored
  "the regex re anchored at its text's start (Matcher.lookingAt). Under COMMENTS a `#` comment runs to the end of its
   line, so the group closes on a line of its own there. MEASURED before (2026-12-17, the dev image's session):
   lookingAt of (?x) a+ # letters threw PatternSyntaxException \"Unclosed group near index 22\" — the comment took the
   wrapper's ) — where Java's lookingAt matches \"aa\" of \"aaz\""
  [re]
  (let [s (-source re)]
    (re-pattern (str "^(?:" s (if (-x-at-end? s) "\n)" ")")))))

(defn -expand-replacement
  "Java's appendReplacement grammar over the current match c: $n a group's text (as many digits as name a group),
   \\x the character x"
  [this c r]
  (let [n (-group-count (get (-st this) :pattern))]
    (loop [k 0 out ""]
      (if (>= k (count r))
        out
        (let [ch (subs r k (+ k 1))]
          (cond
            (= ch "\\") (if (>= (+ k 1) (count r))
                          (i/throw! "java.lang.IllegalArgumentException" "character to be escaped is missing")
                          (recur (+ k 2) (str out (subs r (+ k 1) (+ k 2)))))
            (= ch "$")
              (let [d0 (if (< (+ k 1) (count r)) (subs r (+ k 1) (+ k 2)) "")
                    v0 (parse-long d0)]
                (if (or (nil? v0) (= d0 "-") (= d0 "+"))
                  (i/throw! "java.lang.IllegalArgumentException" "Illegal group reference")
                  (let [e (loop [e (+ k 2) g v0]
                            (if (and (< e (count r)) (not (nil? (parse-long (subs r e (+ e 1)))))
                                     (<= (+ (* g 10) (parse-long (subs r e (+ e 1)))) n))
                              (recur (+ e 1) (+ (* g 10) (parse-long (subs r e (+ e 1)))))
                              [e g]))]
                    (when (> (second e) n) (i/throw! "java.lang.IndexOutOfBoundsException" (str "No group " (second e))))
                    (recur (first e) (str out (or (-group-text c (second e)) ""))))))
            :else (recur (+ k 1) (str out ch))))))))

(defn quoteReplacement
  "Matcher/quoteReplacement: s with every \\ and $ escaped by a backslash"
  [s]
  (cs/join "" (map (fn [k] (let [c (subs s k (+ k 1))] (if (or (= c "\\") (= c "$")) (str "\\" c) c)))
                   (range (count s)))))

(defn -to-string [this]
  (let [st (-st this) c (get st :cur)]
    (str (str "java.util.regex.Matcher[pattern=" (-pattern-text (get st :pattern)) " region=" (get st :from) ","
              (get st :to))
         " lastmatch=" (if (nil? c) "" (-whole (nth c 2))) "]")))

(defn -replace [this r once]
  (let [st (-st this)
        s  (get st :input)
        re (get st :pattern)]
    (reset! (get this :state) (-fresh re s))
    (if once (cs/replace-first s re r) (cs/replace s re r))))

(i/register-class! "java.util.regex.Matcher"
  {:super "java.lang.Object"
   :interfaces ["java.util.regex.MatchResult"]
   :methods
   {"find"        (fn ([this] (-find! this)) ([this start] (-find-from! this start)))
    "matches"     (fn [this] (let [st (-st this)]
                               (-set-match! this (re-matches (get st :pattern) (subs (get st :input) (get st :from) (get st :to))))))
    "lookingAt"   (fn [this] (let [st (-st this)]
                               (-set-match! this (re-find (-anchored (get st :pattern)) (subs (get st :input) (get st :from) (get st :to))))))
    "group"       (fn
                    ([this] (-whole (nth (-cur this) 2)))
                    ([this g]
                     (if (string? g)
                       (i/throw! "java.lang.IllegalArgumentException" (str "No group with name <" g ">"))
                       (let [c (-cur this)] (-check-group this g) (-group-text c g)))))
    "groupCount"  (fn [this] (-group-count (get (-st this) :pattern)))
    "start"       (fn ([this] (-start this 0)) ([this g] (-start this g)))
    "end"         (fn ([this] (-end this 0)) ([this g] (-end this g)))
    "hitEnd"      (fn [this] (get (-st this) :hit))
    "requireEnd"  (fn [this] false)
    "reset"       (fn
                    ([this] (reset! (get this :state) (-fresh (get (-st this) :pattern) (get (-st this) :input))) this)
                    ([this s] (reset! (get this :state) (-fresh (get (-st this) :pattern) (str s))) this))
    "pattern"     (fn [this] (get (-st this) :pattern))
    "usePattern"  (fn [this p]
                    (when (nil? p) (i/throw! "java.lang.IllegalArgumentException" "Pattern cannot be null"))
                    (swap! (get this :state) (fn [st] (assoc st :pattern p :walk nil :cur nil))) this)
    "region"      (fn [this start end]
                    (let [n (count (get (-st this) :input))]
                      (when (or (< start 0) (> start n)) (i/throw! "java.lang.IndexOutOfBoundsException" "start"))
                      (when (or (< end 0) (> end n)) (i/throw! "java.lang.IndexOutOfBoundsException" "end"))
                      (when (> start end) (i/throw! "java.lang.IndexOutOfBoundsException" "start > end"))
                      (reset! (get this :state) (assoc (-fresh (get (-st this) :pattern) (get (-st this) :input))
                                                       :from start :to end))
                      this))
    "regionStart" (fn [this] (get (-st this) :from))
    "regionEnd"   (fn [this] (get (-st this) :to))
    "hasTransparentBounds" (fn [this] (get (-st this) :transparent))
    "useTransparentBounds" (fn [this b] (swap! (get this :state) (fn [st] (assoc st :transparent b))) this)
    "hasAnchoringBounds"   (fn [this] (get (-st this) :anchoring))
    "useAnchoringBounds"   (fn [this b] (swap! (get this :state) (fn [st] (assoc st :anchoring b))) this)
    "replaceAll"  (fn [this r] (-replace this r false))
    "replaceFirst" (fn [this r] (-replace this r true))
    "appendReplacement" (fn [this sb r]
                          (let [c  (-cur this)
                                st (-st this)]
                            (i/invoke sb "append" (subs (get st :input) (get st :append) (first c)))
                            (i/invoke sb "append" (-expand-replacement this c r))
                            (swap! (get this :state) (fn [x] (assoc x :append (second c))))
                            this))
    "appendTail"  (fn [this sb]
                    (let [st (-st this)]
                      (i/invoke sb "append" (subs (get st :input) (get st :append)))
                      sb))
    "toMatchResult" (fn [this] (i/new-object "java.util.regex.Matcher" {:state (atom (-st this))}))
    "toString"    (fn [this] (-to-string this))}})

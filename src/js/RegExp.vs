(ns js.RegExp
  "js.RegExp — JavaScript's RegExp over ValueScript's regex engine (CLJSJ; docs/cljs-compat/design.md §5).

   A CLJS regex literal #\"…\" is the engine's own regex and reads as a RegExp with no flags. (js/RegExp. src flags)
   is a box of class js.RegExp holding the compiled regex (:vs-re) and JavaScript's properties: source, flags, global,
   ignoreCase, multiline, sticky, lastIndex. The engine is a Pike VM (program-runtime.wat): character classes, groups,
   non-capturing groups, alternation, greedy and lazy quantifiers, anchors, \\b. It serves no inline flag, lookaround,
   backreference, named group or non-ASCII class range — a pattern that needs one is refused when it is compiled.
   The flags it lacks are rewritten into the pattern: `i` (each ASCII letter becomes a two-case class) and `s` (`.`
   becomes [\\s\\S]); `m` has no rewriting that keeps the match text, so it is refused (a SyntaxError).

   Match positions — what exec, lastIndex, replace and split need — come from the engine's own left-to-right walk:
   re-seq and clojure.string/split (limit -1) walk a string identically, so the k-th match starts where the parts and
   matches before it end. A search from a lastIndex past 0 sees the walk from 0 (an overlapping later match is not
   found — recorded). Offsets are byte offsets, as every string offset on this runtime."
  (:require [vs.cljs :as j]))

;; ── the pattern rewrites for the flags the engine lacks ──────────────────────────────────────────────────────────
(defn- letter? [c] (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122))))
(defn- other-case [c] (if (<= c 90) (+ c 32) (- c 32)))

(defn- rewrite
  "src with each ASCII letter outside an escape made case-insensitive (`i?`) and each bare `.` matching a newline
   too (`s?`): a letter outside a class becomes [aA], inside a class both cases are listed"
  [src i? s?]
  (let [n (vs.core/byte-count src)]
    (loop [k 0 in-class false out []]
      (if (>= k n)
        (apply str out)
        (let [c (.charCodeAt src k)]
          (cond
            (= c 92) (recur (+ k 2) in-class (conj out (vs.core/byte-subs src k (min n (+ k 2)))))          ; an escape: kept whole
            (and (= c 91) (not in-class)) (recur (inc k) true (conj out "["))
            (and (= c 93) in-class) (recur (inc k) false (conj out "]"))
            (and i? (letter? c))
            (let [a (vs.core/byte-subs src k (inc k)) b (str (char (other-case c)))]
              (recur (inc k) in-class (conj out (if in-class (str a b) (str "[" a b "]")))))
            (and s? (= c 46) (not in-class)) (recur (inc k) in-class (conj out "[\\s\\S]"))
            :else (recur (inc k) in-class (conj out (vs.core/byte-subs src k (inc k))))))))))

(defn- flag? [flags ch] (not (nil? (clojure.string/index-of flags ch))))

(defn compile-source
  "the engine's regex for JavaScript pattern text `src` under `flags`"
  [src flags]
  (when (flag? flags "m")
    (throw (j/js-error "js.SyntaxError" (str "Invalid regular expression: /" src "/" flags ": the m flag is not supported on this runtime"))))
  (let [i? (flag? flags "i") s? (flag? flags "s")]
    (try (re-pattern (if (or i? s?) (rewrite src i? s?) src))
         (catch :default _
           (throw (j/js-error "js.SyntaxError" (str "Invalid regular expression: /" src "/" flags ": unsupported on this runtime")))))))

(defn make
  "a RegExp box of pattern text `src` and `flags`"
  [src flags]
  (let [src (if (nil? src) "(?:)" (j/to-str src))
        flags (if (nil? flags) "" (j/to-str flags))
        b (j/make-box "js.RegExp" [["source" src] ["flags" flags] ["global" (flag? flags "g")]
                                   ["ignoreCase" (flag? flags "i")] ["multiline" (flag? flags "m")]
                                   ["sticky" (flag? flags "y")] ["lastIndex" 0]])]
    (assoc b :vs-re (compile-source src flags))))

(defn regexp?
  "is x a RegExp: a CLJS regex literal or a RegExp box"
  [x]
  (or (vs.core/rt-regex? x) (and (map? x) (= (get x :vs-type) "js.RegExp"))))

(defn engine-re
  "the engine's regex for a RegExp box, a CLJS regex, or a string (new RegExp(string))"
  [x]
  (cond (vs.core/rt-regex? x) x
        (and (map? x) (contains? x :vs-re)) (get x :vs-re)
        :else (compile-source (j/to-str x) "")))

(defn global? [x] (and (map? x) (= true (j/get-prop x "global"))))
(defn sticky? [x] (and (map? x) (= true (j/get-prop x "sticky"))))

;; ── match positions ──────────────────────────────────────────────────────────────────────────────────────────────
(defn matches
  "every match of `re` (an engine regex) in s, left to right, as [start end groups] — groups the vector of the match
   and its groups (nil for a group that took no part)"
  [re s]
  (let [ms (re-seq re s)]
    (if (nil? ms)
      []
      (let [parts (clojure.string/split s re -1)
            texts (map (fn [m] (if (vector? m) (nth m 0) m)) ms)
            ;; a zero-width match at 0 makes no leading part (Java's split): put the empty part back
            parts (if (and (= "" (first texts)) (= (count parts) (count ms))) (vec (cons "" parts)) parts)]
        (loop [k 0 at 0 ms ms out []]
          (if (empty? ms)
            out
            (let [m (first ms)
                  t (if (vector? m) (nth m 0) m)
                  start (+ at (vs.core/byte-count (nth parts k "")))
                  end (+ start (vs.core/byte-count t))]
              (recur (inc k) end (rest ms) (conj out [start end (if (vector? m) m [m])])))))))))

(defn first-match-from
  "the first match of `re` in s starting at or after `from` (sticky?: exactly at it), or nil"
  [re s from sticky]
  (loop [ms (matches re s)]
    (cond (empty? ms) nil
          (< (nth (first ms) 0) from) (recur (rest ms))
          (and sticky (not (= (nth (first ms) 0) from))) nil
          :else (first ms))))

(defn exec-result
  "an exec / match result: a fresh array of the match and its groups"
  [m]
  (j/array-of (nth m 2)))

(defn exec
  "RegExp.prototype.exec: the match array, or nil; a global or sticky RegExp searches from its lastIndex and moves it"
  [rx s]
  (let [s (j/to-str s)
        re (engine-re rx)
        g? (or (global? rx) (sticky? rx))
        from (if g? (let [li (j/get-prop rx "lastIndex")] (if (number? li) li 0)) 0)
        m (if (> from (vs.core/byte-count s)) nil (first-match-from re s from (sticky? rx)))]
    (when g? (j/set-prop! rx "lastIndex" (if (nil? m) 0 (let [e (nth m 1)] (if (= e (nth m 0)) (inc e) e)))))
    (if (nil? m) nil (exec-result m))))

(defn test-re
  "RegExp.prototype.test"
  [rx s]
  (if (or (global? rx) (sticky? rx))
    (not (nil? (exec rx s)))
    (not (nil? (re-find (engine-re rx) (j/to-str s))))))

;; ── replacement: JavaScript's $ grammar ──────────────────────────────────────────────────────────────────────────
(defn expand-replacement
  "JavaScript's replacement string `r` for match m of s: $$ $ · $& the match · $` before it · $' after it · $n / $nn a
   group (empty when it took no part); anything else literally"
  [r s m]
  (let [n (vs.core/byte-count r)
        groups (nth m 2)
        ng (dec (count groups))]
    (loop [k 0 out []]
      (if (>= k n)
        (apply str out)
        (let [c (.charCodeAt r k)]
          (if (and (= c 36) (< (inc k) n))
            (let [d (.charCodeAt r (inc k))]
              (cond
                (= d 36) (recur (+ k 2) (conj out "$"))
                (= d 38) (recur (+ k 2) (conj out (nth groups 0)))
                (= d 96) (recur (+ k 2) (conj out (vs.core/byte-subs s 0 (nth m 0))))
                (= d 39) (recur (+ k 2) (conj out (vs.core/byte-subs s (nth m 1))))
                (and (>= d 48) (<= d 57))
                (let [d2 (if (< (+ k 2) n) (.charCodeAt r (+ k 2)) -1)
                      two (if (and (>= d2 48) (<= d2 57)) (+ (* 10 (- d 48)) (- d2 48)) -1)
                      one (- d 48)]
                  (cond (and (> two 0) (<= two ng)) (recur (+ k 3) (conj out (or (nth groups two) "")))
                        (and (> one 0) (<= one ng)) (recur (+ k 2) (conj out (or (nth groups one) "")))
                        :else (recur (inc k) (conj out "$"))))
                :else (recur (inc k) (conj out "$"))))
            (recur (inc k) (conj out (vs.core/byte-subs r k (inc k))))))))))

(defn replace-matches
  "s with each match in `ms` replaced by `rep`: a function called with the match, its groups, its offset and s (as
   JavaScript calls a replacer — a CLJS (fn [m] …) takes the first ones, call-flex), or a replacement string in
   JavaScript's $ grammar"
  [s ms rep]
  (loop [ms ms at 0 out []]
    (if (empty? ms)
      (apply str (conj out (vs.core/byte-subs s at)))
      (let [m (first ms)
            r (if (or (fn? rep) (and (map? rep) (fn? (get rep :vs-call))))
                (j/to-str (j/call-flex rep (conj (vec (nth m 2)) (nth m 0) s)))
                (expand-replacement (j/to-str rep) s m))]
        (recur (rest ms) (nth m 1) (conj out (vs.core/byte-subs s at (nth m 0)) r))))))

(defn string-replace
  "String.prototype.replace / replaceAll with a RegExp pattern: every match when global (or `all?`), else the first"
  [s rx rep all?]
  (let [re (engine-re rx)
        ms (matches re s)
        ms (if (or all? (global? rx)) ms (if (empty? ms) [] [(first ms)]))]
    (when (global? rx) (j/set-prop! rx "lastIndex" 0))
    (replace-matches s ms rep)))

(defn string-split
  "String.prototype.split by a RegExp: the parts between matches, each match's groups between them (JavaScript's
   rule), at most `limit` items"
  [s rx limit]
  (let [re (engine-re rx)
        ms (filter (fn [m] (not (and (= (nth m 0) (nth m 1)) (or (= (nth m 0) 0) (= (nth m 0) (vs.core/byte-count s)))))) (matches re s))
        items (loop [ms ms at 0 out []]
                (if (empty? ms)
                  (conj out (vs.core/byte-subs s at))
                  (let [m (first ms)]
                    (recur (rest ms) (nth m 1) (into (conj out (vs.core/byte-subs s at (nth m 0))) (rest (nth m 2)))))))
        items (if (and (= (vs.core/byte-count s) 0) (seq (matches re s))) [] items)]
    (j/array-of (if (and (number? limit) (>= limit 0)) (take limit items) items))))

(defn string-match
  "String.prototype.match: a global RegExp's every match text, else the first match's array; nil for none"
  [s rx]
  (if (global? rx)
    (let [ms (matches (engine-re rx) s)]
      (j/set-prop! rx "lastIndex" 0)
      (if (empty? ms) nil (j/array-of (map (fn [m] (nth (nth m 2) 0)) ms))))
    (let [ms (matches (engine-re rx) s)]
      (if (empty? ms) nil (exec-result (first ms))))))

(defn string-search
  "String.prototype.search: the first match's offset, or -1"
  [s rx]
  (let [ms (matches (engine-re rx) s)] (if (empty? ms) -1 (nth (first ms) 0))))

;; ── the class and the global ─────────────────────────────────────────────────────────────────────────────────────
(j/register-class! "js.RegExp"
  {:super "js.Object"
   :methods {"exec" (fn [rx s] (exec rx s))
             "test" (fn [rx s] (test-re rx s))
             "toString" (fn [rx] (str "/" (j/get-prop rx "source") "/" (j/get-prop rx "flags")))}
   :getters {"source" (fn [rx] (if (vs.core/rt-regex? rx) (str rx) nil))
             "flags" (fn [rx] "")
             "global" (fn [rx] false)
             "lastIndex" (fn [rx] 0)}})

(def ctor
  (j/register-global! "RegExp"
    (j/make-ctor "js.RegExp"
                 (fn [& args] (let [p (nth args 0 nil) f (nth args 1 nil)]
                                (if (and (regexp? p) (nil? f) (map? p)) p
                                    (make (if (vs.core/rt-regex? p) (str p) (if (map? p) (j/get-prop p "source") p)) f))))
                 (fn [& args] (let [p (nth args 0 nil) f (nth args 1 nil)]
                                (if (and (regexp? p) (nil? f)) p
                                    (make (if (vs.core/rt-regex? p) (str p) (if (map? p) (j/get-prop p "source") p)) f))))
                 [])))

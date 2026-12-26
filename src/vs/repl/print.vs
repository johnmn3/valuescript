(ns vs.repl.print
  "vs.repl.print — the REPL's printer: a value's printed form, bounded INSIDE the walk (vs/repl/OUTPUT-CONTROL.md).

   `pr-str` of an infinite lazy seq never returns, so a bound on the printed TEXT alone cannot stop it: the hang is in
   the printer. `render` walks the value itself — collections element by element, leaves through `pr-str` — and
   honors three bounds as it goes:

     :length    *print-length*  at most n items of each collection, then `...`             (nil: unbounded)
     :level     *print-level*   collections nested deeper than n print as `#`             (nil: unbounded)
     :limit     the byte budget  the walk STOPS once it has produced this many bytes       (nil: unbounded)

   :length and :level are Clojure's semantics (clojure.core/print-sequential): `[1 2 ...]`, `{:a 1, ...}`, `[1 #]`, a
   level of 0 prints any collection as `#`. :limit is the REPL's: the text is cut at the budget (never inside a UTF-8
   sequence) and the walk ends there — nothing past the budget is realized. With all three nil the text equals
   `pr-str`'s (the leaves are pr-str's own; the collections are spelled as pr-str spells them).

   :readably false is `print`'s mode: as Clojure's print (*print-readably* nil), a string or a char prints bare at any
   depth — `(print-str [\"a\" \\b])` is `[a b]`, as in a compiled program (UP1 C6, core.vs prog-h-pr-join) — each leaf
   through print-str; with all three bounds nil the text equals print-str's.

   A record prints with its class's name, `#user.P{:x 1, :y 2}`, its fields first, as pr-str prints it. In a program
   that gave print-method a method of its own, an unbounded render is pr-str's / print-str's text: the core's printer
   asks the methods. MEASURED before (2026-12-25): `(pr-str (->P 1 2))` in a session answered {:x 1, :y 2}, and a
   method for :type metadata was never asked.

   No IO, no session: the caller passes the bounds (vs.repl.session `print-opts` reads them from the session — the
   seam a per-evaluation binding layer would fill instead)." {:vs/lang true}
  (:require [clojure.string :as str]))

;; ── the output: pieces under a byte budget ──────────────────────────────────────────────────────────────────
;; The walk's state is a vector [parts used full limit] — atoms, not a map: building a small keyword map costs ~95 us
;; in this runtime and two atoms ~20 us (MEASURED, 100,000 iterations each), and the REPL prints through here on every
;; `println`. The bounds travel as arguments for the same reason.

(defn utf8-floor
  "the largest cut <= k of byte string s that does not fall inside a UTF-8 sequence"
  [s k]
  (loop [j k]
    (if (and (> j 0) (< j (count s)) (let [b (.charCodeAt s j)] (and (>= b 128) (< b 192))))
      (recur (dec j))
      j)))

(defn- state [limit] [(atom []) (atom 0) (atom false) limit])

(defn- full? [st] @(nth st 2))

(defn- emit!
  "appends s, or the part of it the budget has room for — then the budget is full and every later emit is nothing"
  [st s]
  (when-not @(nth st 2)
    (let [lim (nth st 3) used @(nth st 1) n (count s)]
      (if (or (nil? lim) (<= (+ used n) lim))
        (do (swap! (nth st 0) conj s) (reset! (nth st 1) (+ used n)))
        (let [k (utf8-floor s (max 0 (- lim used)))]
          (when (> k 0) (swap! (nth st 0) conj (subs s 0 k)))
          (reset! (nth st 1) (+ used k))
          (reset! (nth st 2) true))))))

;; ── the walk ────────────────────────────────────────────────────────────────────────────────────────────────

(declare walk)

(defn- shim?
  "a value of a host class, which the runtime holds as a map with the class's name in :vs-type (an #inst, a Class, an
   exception; a record's or a deftype's name has a `/`): pr-str knows its form. MEASURED before (2026-12-25): `#inst
   \"2020-01-01\"` at the REPL answered {:vs-type \"java.util.Date\", :millis 1577836800000}"
  [v]
  (and (map? v) (not (sorted? v)) (let [t (get v :vs-type)] (and (string? t) (not (str/includes? t "/"))))))

(defn printed-coll?
  "v is printed by the walk (a collection — possibly infinite); anything else is one pr-str"
  [v]
  (or (and (map? v) (not (shim? v))) (vector? v) (set? v) (seq? v)))

(defn- items!
  "a collection's items between open and close, sep between them, at most len of them (Clojure's rule: the items,
   then `...` when more remain); each item through item!. Stops the moment the budget is full: an infinite seq is
   realized no further than the budget lets the text grow."
  [st len open sep close coll item!]
  (emit! st open)
  (loop [s (seq coll) n 0]
    (when (and s (not (full? st)))
      (if (and len (>= n len))
        (emit! st "...")
        (do (item! (first s))
            (let [nx (next s)]
              (when nx (emit! st sep))
              (recur nx (inc n)))))))
  (emit! st close))

(defn- walk
  "v's printed form into st under len (items per collection) and lvl (levels left; nil: unbounded); a leaf is pr-str's,
   or print-str's when readably? is false (print's mode: a string or a char bare at any depth, as Clojure's print and
   the language's print-str — UP1 C6. MEASURED before, bake 4: `(print-str [\"a\" \"b\"])` answered `[a b]` and this
   walk `[\"a\" \"b\"]`, vs/repl/test/print_test.vs)"
  [st len lvl readably? v]
  (cond
    (full? st) nil
    (printed-coll? v)
    (let [v (vs.core/flat-promote v)                                            ;; a record from its constructor is a struct: as its map
          fs (vs.core/prog-h-rec-fields v)                                     ;; a record's declared fields, else nil
          nm (if (nil? fs) "" (str "#" (vs.core/prog-h-rec-class v)))]
     (if (and lvl (<= lvl 0))
      (emit! st (str nm "#"))
      (let [l (if lvl (dec lvl) nil)
            one (fn [x] (walk st len l readably? x))]
        (cond
          ;; a map entry is a [k v] vector here (`key` / `val` are not in the core a program links over)
          (map? v) (items! st len (str nm "{") ", " "}" (if (nil? fs) v (vs.core/prog-h-rec-entries v fs))
                           (fn [e] (one (nth e 0)) (emit! st " ") (one (nth e 1))))
          (vector? v) (items! st len "[" " " "]" v one)
          (set? v) (items! st len "#{" " " "}" v one)
          :else (items! st len "(" " " ")" v one)))))
    :else (emit! st (if (false? readably?) (print-str v) (pr-str v)))))

(defn render*
  "v's printed form under the bounds -> [text truncated?]: len *print-length*, lvl *print-level*, limit the byte
   budget (each nil: unbounded), readably? false for print's mode. truncated? is true when the budget stopped it. A
   value that is not a collection is one pr-str / print-str, cut to the budget — no walk, no state."
  [v len lvl limit readably?]
  (if (and (printed-coll? v) (or len lvl limit (nil? (vs.core/prog-h-pm-user))))
    (let [st (state limit)]
      (walk st len lvl readably? v)
      [(apply bytes @(nth st 0)) (full? st)])
    (let [t (if (false? readably?) (print-str v) (pr-str v))]
      (if (and limit (> (count t) limit))
        [(subs t 0 (utf8-floor t limit)) true]
        [t false]))))

(defn render
  "v's printed form under opts {:length :level :limit :readably} -> [text truncated?] (render*)"
  [v opts]
  (render* v (:length opts) (:level opts) (:limit opts) (:readably opts)))

(defn pr-limited
  "the readable printed form of v under opts' :length / :level (no byte budget) — what `pr-str` answers in a session"
  [v opts]
  (nth (render* v (:length opts) (:level opts) nil true) 0))

(defn print-limited
  "print-str's form of v under opts' :length / :level (no byte budget)"
  [v opts]
  (nth (render* v (:length opts) (:level opts) nil false) 0))

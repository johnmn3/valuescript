(ns veil.search
  "Search / Replace — find text in documents.

   SearchCursor walks the document text matching literal strings or
   regexes. SearchState tracks active query and match highlights.

   Phase 10 of the Veil code editor."
  (:require [clojure.string :as str]
            [veil.text :as t]
            [veil.rangeset :as rs]))

;; ── String + regex helpers ─────────────────────────────────────────
;; Offsets count bytes (vs.core/byte-count, byte-subs, byte-index-of), as everywhere in veil.

(defn- index-of-from
  "First index of `needle` in `s` at or after `start`, or -1 (the
   indexOf(needle, start) this file was written against)."
  [s needle start]
  (if (> start (vs.core/byte-count s))
    -1
    (let [i (vs.core/byte-index-of s needle start)]
      (if (nil? i) -1 i))))

(defn- regex-matches
  "Every non-overlapping match of `pattern` in `text`, left to right, as
   {:from :to :match}. The served regex subset gives no match offsets, so
   each one is read from a lazy prefix group: re-seq over
   ([\\s\\S]*?)(pattern) walks the matches in order, and group 1 is the gap
   before each match. An empty match moves the next search on by one
   character — re-seq's rule, and the old exec loop's lastIndex bump."
  [text pattern]
  (let [re (re-pattern (str "([\\s\\S]*?)(" pattern ")"))]
    (loop [ms (re-seq re text) pos 0 acc []]
      (if (empty? ms)
        acc
        (let [[whole gap m] (first ms)
              from (+ pos (vs.core/byte-count gap))
              to   (+ from (vs.core/byte-count m))
              nxt  (if (= "" whole)
                     (+ to (vs.core/byte-count (re-find #"^[\s\S]" (vs.core/byte-subs text to))))
                     to)]
          (recur (rest ms) nxt (conj acc {:from from :to to :match m})))))))

(defn- lower-pattern
  "A regex pattern with its literal characters lower-cased and every
   escape (`\\` and the character after it) kept as written, so `\\D` stays
   a class while `A` becomes `a`. Matched against lower-cased text it is
   the case-insensitive search the served subset has no flag for (a hex
   escape of an upper-case letter, `\\x41`, stays upper-case and so no
   longer matches)."
  [pattern]
  (loop [i 0 out ""]
    (if (>= i (count pattern))
      out
      (let [c (subs pattern i (inc i))]
        (if (and (= c "\\") (< (inc i) (count pattern)))
          (recur (+ i 2) (str out c (subs pattern (inc i) (+ i 2))))
          (recur (inc i) (str out (str/lower-case c))))))))

;; ── Search cursor ──────────────────────────────────────────────────

(defn search-literal
  "Find all occurrences of `query` in the document text.
   Returns a vector of {:from :to} match ranges."
  [doc query]
  (if (or (nil? query) (= "" query))
    []
    (let [text (t/text->string doc)
          qlen (vs.core/byte-count query)]
      (loop [start 0 matches []]
        (let [idx (index-of-from text query start)]
          (if (= -1 idx)
            matches
            (recur (+ idx 1)
                   (conj matches {:from idx :to (+ idx qlen)}))))))))

(defn search-regex
  "Find all regex matches in the document text.
   pattern: a regex string. flags: regex flags string (e.g. 'gi').
   Returns a vector of {:from :to :match str} ranges."
  [doc pattern flags]
  (if (or (nil? pattern) (= "" pattern))
    []
    (let [text (t/text->string doc)]
      ;; every search is global (the old "g" flag); "i" folds case
      (if (str/includes? (or flags "") "i")
        ;; lower-casing changes no offset (it maps A-Z only), so the
        ;; offsets found in the folded text index the original
        (loop [ms (regex-matches (str/lower-case text) (lower-pattern pattern))
               matches []]
          (if (empty? ms)
            matches
            (let [m (first ms)]
              (recur (rest ms)
                     (conj matches (assoc m :match (vs.core/byte-subs text (:from m) (:to m))))))))
        (regex-matches text pattern)))))

;; ── Search query ───────────────────────────────────────────────────

(defn make-query
  "Create a search query.
   text: search string. opts: {:regex bool :case-sensitive bool :whole-word bool}"
  ([text] (make-query text {}))
  ([text opts]
   {:type :search-query
    :text text
    :regex (boolean (:regex opts))
    :case-sensitive (boolean (:case-sensitive opts))
    :whole-word (boolean (:whole-word opts))}))

(defn find-matches
  "Execute a search query on a document. Returns vector of {:from :to} ranges."
  [doc query]
  (let [text (:text query)]
    (if (:regex query)
      (let [flags (if (:case-sensitive query) "g" "gi")]
        (search-regex doc text flags))
      ;; Literal search
      (if (:case-sensitive query)
        (search-literal doc text)
        ;; Case-insensitive: lowercase both
        (let [doc-str (.toLowerCase (t/text->string doc))
              q-lower (.toLowerCase text)
              qlen (vs.core/byte-count q-lower)]
          (loop [start 0 matches []]
            (let [idx (index-of-from doc-str q-lower start)]
              (if (= -1 idx)
                matches
                (recur (+ idx 1)
                       (conj matches {:from idx :to (+ idx qlen)}))))))))))

;; ── Match highlights as RangeSet ───────────────────────────────────

(defn matches->rangeset
  "Convert match ranges to a RangeSet for highlighting."
  [matches]
  (rs/range-set-of
    (loop [i 0 result []]
      (if (>= i (count matches))
        result
        (let [m (nth matches i)]
          (recur (inc i) (conj result {:from (:from m)
                                       :to (:to m)
                                       :val "search-match"})))))))

;; ── Replace ────────────────────────────────────────────────────────

(defn replace-match
  "Create a change spec to replace a single match.
   match: {:from :to}. replacement: string."
  [match replacement]
  {:from (:from match) :to (:to match) :insert replacement})

(defn replace-all-specs
  "Create change specs to replace all matches (applied back-to-front).
   matches: sorted vector of {:from :to}. replacement: string."
  [matches replacement]
  ;; Apply from end to start so positions don't shift
  (loop [i (dec (count matches)) result []]
    (if (< i 0)
      result
      (recur (dec i)
             (conj result (replace-match (nth matches i) replacement))))))

;; ── Search state ───────────────────────────────────────────────────

(defn make-search-state
  "Create initial search state."
  []
  {:type :search-state
   :query nil
   :matches []
   :current-match -1
   :range-set (rs/empty-range-set)})

(defn update-search
  "Update search state with a new query."
  [search-state doc query]
  (let [matches (find-matches doc query)]
    (assoc search-state
      :query query
      :matches matches
      :current-match (if (pos? (count matches)) 0 -1)
      :range-set (matches->rangeset matches))))

(defn next-match
  "Advance to the next match (wraps around)."
  [search-state]
  (let [n (count (:matches search-state))]
    (if (zero? n)
      search-state
      (assoc search-state
        :current-match (mod (inc (:current-match search-state)) n)))))

(defn prev-match
  "Go to the previous match (wraps around)."
  [search-state]
  (let [n (count (:matches search-state))]
    (if (zero? n)
      search-state
      (assoc search-state
        :current-match (mod (+ (dec (:current-match search-state)) n) n)))))

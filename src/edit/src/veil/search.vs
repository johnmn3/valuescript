(ns veil.search
  "Search / Replace — find text in documents.

   SearchCursor walks the document text matching literal strings or
   regexes. SearchState tracks active query and match highlights.

   Phase 10 of the Veil code editor." {:vs/lang true}
  (:require [veil.text :as t]
            [veil.rangeset :as rs])
  (:refer-clojure :exclude [aget]))

;; ── Search cursor ──────────────────────────────────────────────────

(defn search-literal
  "Find all occurrences of `query` in the document text.
   Returns a vector of {:from :to} match ranges."
  [doc query]
  (if (or (nil? query) (= "" query))
    []
    (let [text (t/text->string doc)
          qlen (.-length query)]
      (loop [start 0 matches []]
        (let [idx (__vs-rt-str-find text query start)]
          (if (nil? idx)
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
    (let [text (t/text->string doc)
          re (js/RegExp. pattern (str flags (when (not (some (fn [c] (= c \g)) flags)) "g")))]
      (loop [matches []]
        (let [m (.exec re text)]
          (if (nil? m)
            matches
            (let [match-str (aget m 0)
                  idx (.-index m)]
              ;; Prevent infinite loop on zero-length matches
              (when (= (.-lastIndex re) idx)
                (set! (.-lastIndex re) (inc idx)))
              (recur (conj matches {:from idx
                                    :to (+ idx (.-length match-str))
                                    :match match-str})))))))))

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
              qlen (.-length q-lower)]
          (loop [start 0 matches []]
            (let [idx (__vs-rt-str-find doc-str q-lower start)]
              (if (nil? idx)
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

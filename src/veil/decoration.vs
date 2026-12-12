(ns veil.decoration
  "Decoration types and rendering pipeline.

   Four decoration types (port from CM6):
   - Mark:    wraps text in a span with CSS classes
   - Widget:  inserts a custom element at a position
   - Replace: hides or replaces a range (code folding)
   - Line:    adds attributes to a line container element

   Plus a simple keyword-based syntax highlighter and the
   decorate-line pipeline that turns text + decorations into hiccup.

   Phase 7 of the Veil code editor."
  (:require [veil.rangeset :as rs]))

;; ── Decoration constructors ───────────────────────────────────────

(defn mark-deco
  "Create a mark decoration that wraps text [from, to) with a CSS class."
  [from to css-class]
  {:type :mark :from from :to to :class css-class})

(defn widget-deco
  "Create a widget decoration at pos.
   widget-fn: (fn [] hiccup) returns hiccup for the widget.
   side: -1 = before cursor, 1 = after cursor at same position."
  [pos widget-fn side]
  {:type :widget :pos pos :widget widget-fn :side side})

(defn replace-deco
  "Create a replace decoration that hides [from, to).
   widget-fn: nil to just hide, or (fn [] hiccup) to show a replacement."
  [from to widget-fn]
  {:type :replace :from from :to to :widget widget-fn})

(defn line-deco
  "Create a line decoration that adds a CSS class to a line container.
   line: 1-based line number."
  [line css-class]
  {:type :line-deco :line line :class css-class})

;; ── Decoration to RangeSet ────────────────────────────────────────
;; Note: range-set values go through slab-backed vectors which may
;; not preserve JS function values. We store a simple marker map as
;; the val, and keep the original deco in a parallel lookup vector.

(defn decos->range-set
  "Convert a vector of decorations into a RangeSet.
   Mark and replace decos use their from/to ranges.
   Widget decos use pos as both from and to.
   Line decos are stored separately, not in the RangeSet.
   Returns {:rset range-set :decos original-decos-vector}."
  [decos]
  (let [ranges (loop [i 0 acc []]
                 (if (>= i (count decos))
                   acc
                   (let [d (nth decos i)]
                     (recur (inc i)
                            (case (:type d)
                              :mark    (conj acc {:from (:from d) :to (:to d)
                                                  :val {:type (:type d) :class (:class d) :idx i}})
                              :widget  (conj acc {:from (:pos d) :to (:pos d)
                                                  :val {:type (:type d) :idx i}})
                              :replace (conj acc {:from (:from d) :to (:to d)
                                                  :val {:type (:type d) :idx i}})
                              acc)))))
        sorted (sort-by (fn [x] (:from x)) ranges)]
    {:rset (rs/range-set-of sorted) :decos decos}))

(defn line-decos
  "Extract line decorations from a vector of decorations.
   Returns a map of {line-number -> [css-classes...]}."
  [decos]
  (loop [i 0 acc {}]
    (if (>= i (count decos))
      acc
      (let [d (nth decos i)]
        (if (= :line-deco (:type d))
          (let [ln (:line d)
                existing (or (get acc ln) [])]
            (recur (inc i) (assoc acc ln (conj existing (:class d)))))
          (recur (inc i) acc))))))

;; ── Mark merging (class combination) ──────────────────────────────

(defn merge-classes
  "Merge two CSS class strings."
  [a b]
  (if (nil? a) b
    (if (nil? b) a
      (str a " " b))))

;; ── Span collection (inlined iteration) ──────────────────────────

(defn collect-spans-in-range
  "Collect all spans from a range-set within [vf, vt).
   Returns a vector of {:rf :rt :val} maps where val is the marker map."
  [rset vf vt]
  (if (or (nil? rset) (rs/range-set-empty? rset))
    []
    (let [chunks (:chunks rset)
          cpos   (:chunk-pos rset)
          base-spans
          (loop [ci 0 outer-acc []]
            (if (>= ci (count chunks))
              outer-acc
              (let [base (nth cpos ci)
                    chunk (nth chunks ci)
                    fa (:from-arr chunk)
                    ta (:to-arr chunk)
                    vs (:values chunk)
                    inner
                    (loop [ri 0 inner-acc []]
                      (if (>= ri (count fa))
                        inner-acc
                        (let [rf (+ base (nth fa ri))
                              rt (+ base (nth ta ri))]
                          (if (and (< rf vt) (> rt vf))
                            (recur (inc ri)
                                   (conj inner-acc {:rf rf :rt rt :val (nth vs ri)}))
                            (recur (inc ri) inner-acc)))))]
                (recur (inc ci) (into outer-acc inner)))))]
      (if (:next-layer rset)
        (into base-spans (collect-spans-in-range (:next-layer rset) vf vt))
        base-spans))))

;; ── decorate-line helpers ─────────────────────────────────────────

(defn collect-marks-for-line
  "Collect mark decorations active on a given line.
   Returns a vector of {:from :to :class} maps clipped to line bounds,
   with from/to as offsets relative to line-from."
  [line-from line-to rset-data]
  (let [rset (:rset rset-data)
        spans (collect-spans-in-range rset line-from line-to)]
    (loop [i 0 acc []]
      (if (>= i (count spans))
        acc
        (let [s (nth spans i)
              v (:val s)]
          (if (= :mark (:type v))
            (let [clipped-from (max (:rf s) line-from)
                  clipped-to   (min (:rt s) line-to)
                  rel-from     (- clipped-from line-from)
                  rel-to       (- clipped-to line-from)]
              (if (< rel-from rel-to)
                (recur (inc i) (conj acc {:from rel-from :to rel-to :class (:class v)}))
                (recur (inc i) acc)))
            (recur (inc i) acc)))))))

(defn collect-replaces-for-line
  "Collect replace decorations active on a given line.
   Returns a vector of {:from :to :widget} maps with line-relative offsets.
   Looks up the original deco for the widget function."
  [line-from line-to rset-data]
  (let [rset (:rset rset-data)
        decos (:decos rset-data)
        spans (collect-spans-in-range rset line-from line-to)]
    (loop [i 0 acc []]
      (if (>= i (count spans))
        acc
        (let [s (nth spans i)
              v (:val s)]
          (if (= :replace (:type v))
            (let [orig (nth decos (:idx v))
                  clipped-from (max (:rf s) line-from)
                  clipped-to   (min (:rt s) line-to)
                  rel-from     (- clipped-from line-from)
                  rel-to       (- clipped-to line-from)]
              (if (< rel-from rel-to)
                (recur (inc i) (conj acc {:from rel-from :to rel-to :widget (:widget orig)}))
                (recur (inc i) acc)))
            (recur (inc i) acc)))))))

;; ── Split points and span generation (pure functional) ────────────

(defn insert-split-point
  "Insert a split point into a sorted vector, maintaining sort order and uniqueness."
  [pts v]
  (if (some (fn [p] (= p v)) pts)
    pts
    (loop [i 0 acc []]
      (if (>= i (count pts))
        (conj acc v)
        (let [p (nth pts i)]
          (if (> p v)
            (into (conj acc v) (subvec pts i))
            (recur (inc i) (conj acc p))))))))

(defn compute-split-points
  "Compute all split points from marks for a line of given length."
  [marks line-len]
  (loop [i 0 pts [0 line-len]]
    (if (>= i (count marks))
      pts
      (let [m (nth marks i)
            pts2 (insert-split-point pts (:from m))
            pts3 (insert-split-point pts2 (:to m))]
        (recur (inc i) pts3)))))

(defn classes-at-offset
  "Get the merged CSS class string for all marks covering a given offset."
  [marks offset]
  (loop [i 0 cls nil]
    (if (>= i (count marks))
      cls
      (let [m (nth marks i)]
        (if (and (<= (:from m) offset) (> (:to m) offset))
          (recur (inc i) (merge-classes cls (:class m)))
          (recur (inc i) cls))))))

(defn is-replaced-at
  "Check if a span [sp-from, sp-to) is inside any replace range.
   Returns the replace map or nil."
  [replaces sp-from sp-to]
  (loop [ri 0]
    (if (>= ri (count replaces))
      nil
      (let [r (nth replaces ri)]
        (if (and (<= (:from r) sp-from) (>= (:to r) sp-to))
          r
          (recur (inc ri)))))))

;; ── decorate-line pipeline ────────────────────────────────────────

(defn decorate-line
  "Given a line's text, its document offset, and a deco-set
   (from decos->range-set), produce a vector of hiccup elements for that line.
   Also accepts a bare RangeSet for backward compat (no widget lookup)."
  [line-text line-from rset-data]
  (let [line-len (vs.core/byte-count line-text)
        line-to  (+ line-from line-len)
        is-wrapped (and (map? rset-data) (some? (:rset rset-data)))]
    (if (= 0 line-len)
      []
      (let [marks (if is-wrapped
                    (collect-marks-for-line line-from line-to rset-data)
                    [])
            replaces (if is-wrapped
                       (collect-replaces-for-line line-from line-to rset-data)
                       [])]
        (if (and (empty? marks) (empty? replaces))
          [line-text]
          (let [all-marks (into marks
                            (loop [i 0 acc []]
                              (if (>= i (count replaces))
                                acc
                                (let [r (nth replaces i)]
                                  (recur (inc i)
                                         (conj acc {:from (:from r) :to (:to r)
                                                    :class nil}))))))
                pts (compute-split-points all-marks line-len)]
            (loop [pi 0 result []]
              (if (>= pi (- (count pts) 1))
                result
                (let [sp-from (nth pts pi)
                      sp-to   (nth pts (inc pi))]
                  (if (= sp-from sp-to)
                    (recur (inc pi) result)
                    (let [rep (is-replaced-at replaces sp-from sp-to)]
                      (if rep
                        (let [wfn (:widget rep)]
                          (if wfn
                            (if (= sp-from (:from rep))
                              (recur (inc pi) (conj result (wfn)))
                              (recur (inc pi) result))
                            (recur (inc pi) result)))
                        (let [cls (classes-at-offset marks sp-from)
                              seg (vs.core/byte-subs line-text sp-from sp-to)]
                          (if cls
                            (recur (inc pi) (conj result [:span {:class cls} seg]))
                            (recur (inc pi) (conj result seg))))))))))))))))

;; ── Simple keyword-based syntax highlighter ───────────────────────

(defn find-all-matches
  "Find all non-overlapping matches of a regex in a string.
   Returns a vector of {:from :to}.

   The served regex subset gives no match offsets, so each one is read
   from a lazy prefix group: re-seq over ([\\s\\S]*?)(pattern) walks the
   matches in order, and group 1 is the gap before each match (an empty
   match moves the next search on by one character, re-seq's rule)."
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
          (recur (rest ms) nxt (conj acc {:from from :to to})))))))

(defn inside-any-range?
  "Check if range m is fully inside any range in ranges."
  [m ranges]
  (loop [si 0]
    (if (>= si (count ranges))
      false
      (let [sm (nth ranges si)]
        (if (and (>= (:from m) (:from sm))
                 (<= (:to m) (:to sm)))
          true
          (recur (inc si)))))))

(defn highlight-line
  "Produce mark decorations for a single line of source code.
   line-text: the text of the line.
   line-from: the document offset where this line starts.
   Returns a vector of mark decoration maps."
  [line-text line-from]
  (let [len (vs.core/byte-count line-text)]
    (if (= 0 len)
      []
      (let [trimmed (vs.core/byte-subs line-text (vs.core/byte-count (re-find #"^\s*" line-text)))
            comment-start (- len (vs.core/byte-count trimmed))]
        (if (and (pos? (vs.core/byte-count trimmed))
                 (= ";" (vs.core/byte-subs trimmed 0 1)))
          [(mark-deco (+ line-from comment-start)
                      (+ line-from len)
                      "comment")]
          (let [kw-matches (find-all-matches line-text ":[a-zA-Z_][a-zA-Z0-9_./*-]*")
                str-matches (find-all-matches line-text "\"[^\"]*\"")
                num-matches (find-all-matches line-text "[0-9]+[.]?[0-9]*")]
            (loop [phase 0 result []]
              (cond
                (= phase 0)
                (let [added (loop [i 0 acc result]
                              (if (>= i (count kw-matches))
                                acc
                                (let [m (nth kw-matches i)]
                                  (recur (inc i)
                                         (conj acc (mark-deco (+ line-from (:from m))
                                                              (+ line-from (:to m))
                                                              "keyword"))))))]
                  (recur 1 added))

                (= phase 1)
                (let [added (loop [i 0 acc result]
                              (if (>= i (count str-matches))
                                acc
                                (let [m (nth str-matches i)]
                                  (recur (inc i)
                                         (conj acc (mark-deco (+ line-from (:from m))
                                                              (+ line-from (:to m))
                                                              "string"))))))]
                  (recur 2 added))

                (= phase 2)
                (loop [i 0 acc result]
                  (if (>= i (count num-matches))
                    acc
                    (let [m (nth num-matches i)]
                      (if (inside-any-range? m str-matches)
                        (recur (inc i) acc)
                        (recur (inc i)
                               (conj acc (mark-deco (+ line-from (:from m))
                                                    (+ line-from (:to m))
                                                    "number")))))))

                :else result))))))))

(defn highlight-lines
  "Produce a RangeSet of mark decorations for syntax highlighting
   across multiple lines.
   line-fn: (fn [line-num] {:from offset :to offset :text string})
   from-line: 1-based start line.
   to-line: 1-based end line (inclusive)."
  [line-fn from-line to-line]
  (let [all-marks (loop [ln from-line acc []]
                    (if (> ln to-line)
                      acc
                      (let [line-info (line-fn ln)
                            marks (highlight-line (:text line-info) (:from line-info))]
                        (recur (inc ln) (into acc marks)))))]
    (decos->range-set all-marks)))

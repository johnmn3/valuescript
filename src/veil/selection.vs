(ns veil.selection
  "Selection model — SelectionRange and EditorSelection.

   Port of CM6's selection types. Ranges are {from, to, flags} maps.
   EditorSelection holds a sorted, non-overlapping vector of ranges
   with a main-index indicating the primary cursor.

   Phase 2 of the Veil code editor." {:vs/lang true}
  (:require [veil.changeset :as cs]))

;; ── Flags encoding ─────────────────────────────────────────────────
;; Bits 0-2: bidi level (7 = unset)
;; Bit 3: assoc-before (cursor sticks to char before)
;; Bit 4: assoc-after  (cursor sticks to char after)
;; Bit 5: inverted     (head before anchor)
;; Bits 6+: goal column (0xFFFFFF = none)

(def ^:const FLAG_INVERTED  32)
(def ^:const NO_GOAL_COLUMN 0xFFFFFF)
(def ^:const DEFAULT_FLAGS  7)  ;; bidi=7 (unset)

;; ── SelectionRange ─────────────────────────────────────────────────

(defn sel-range
  "Create a selection range. from <= to always.
   anchor/head derived from inverted flag."
  ([pos] (sel-range pos pos DEFAULT_FLAGS))
  ([anchor head]
   (sel-range anchor head DEFAULT_FLAGS))
  ([anchor head flags]
   (if (<= anchor head)
     {:from anchor :to head :flags flags}
     {:from head :to anchor :flags (bit-or flags FLAG_INVERTED)})))

(defn range-anchor [r]
  (if (pos? (bit-and (:flags r) FLAG_INVERTED))
    (:to r)
    (:from r)))

(defn range-head [r]
  (if (pos? (bit-and (:flags r) FLAG_INVERTED))
    (:from r)
    (:to r)))

(defn range-empty? [r]
  (= (:from r) (:to r)))

(defn range-map
  "Map a range through a changeset."
  [r changes]
  (let [from (:from r)
        to   (:to r)]
    (if (range-empty? r)
      ;; Cursor: map with assoc from flags
      (let [assoc-dir (if (pos? (bit-and (:flags r) FLAG_INVERTED)) -1 1)
            new-pos (cs/map-pos changes from assoc-dir)]
        (sel-range new-pos new-pos (:flags r)))
      ;; Range: from sticks right (+1), to sticks left (-1) so range contracts
      (let [new-from (cs/map-pos changes from 1)
            new-to   (cs/map-pos changes to -1)]
        (sel-range new-from new-to (:flags r))))))

;; ── EditorSelection ────────────────────────────────────────────────

(defn- ranges-overlap? [a b]
  (and (<= (:from a) (:to b))
       (<= (:from b) (:to a))))

(defn- merge-ranges [a b main-is-a]
  ;; Merge two overlapping ranges, preserving directionality of the main one
  (let [from (min (:from a) (:from b))
        to   (max (:to a) (:to b))
        ref  (if main-is-a a b)]
    {:from from :to to :flags (:flags ref)}))

(defn editor-selection
  "Create an EditorSelection from a vector of ranges and main index.
   Sorts by from-position and merges overlapping ranges."
  ([ranges] (editor-selection ranges 0))
  ([ranges main-index]
   (if (<= (count ranges) 1)
     {:ranges ranges :main-index (min main-index (max 0 (dec (count ranges))))}
     ;; Build indexed pairs, sort, merge
     (let [n (count ranges)
           ;; Create index pairs manually to avoid mapv + range conflict
           indexed (loop [i 0 result []]
                     (if (>= i n)
                       result
                       (recur (inc i)
                              (conj result {:r (nth ranges i) :idx i}))))
           sorted  (sort-by (fn [x] (:from (:r x))) indexed)
           ;; Merge overlapping
           merged (loop [i 1
                         out [(first sorted)]
                         mpos (if (= (:idx (first sorted)) main-index) 0 -1)]
                    (if (>= i (count sorted))
                      {:ranges (loop [j 0 rs []]
                                 (if (>= j (count out))
                                   rs
                                   (recur (inc j) (conj rs (:r (nth out j))))))
                       :main-index (if (>= mpos 0) mpos 0)}
                      (let [cur-entry (nth sorted i)
                            cur  (:r cur-entry)
                            prev (:r (peek out))]
                        (if (ranges-overlap? prev cur)
                          ;; Merge: keep previous entry, extend range
                          (let [merged-r (merge-ranges prev cur
                                           (= (:idx (peek out)) main-index))
                                new-out (conj (pop out)
                                          (assoc (peek out) :r merged-r))
                                new-mpos (if (= (:idx cur-entry) main-index)
                                           (dec (count new-out))
                                           mpos)]
                            (recur (inc i) new-out new-mpos))
                          ;; No overlap
                          (let [new-out (conj out cur-entry)
                                new-mpos (if (= (:idx cur-entry) main-index)
                                           (dec (count new-out))
                                           mpos)]
                            (recur (inc i) new-out new-mpos))))))]
       merged))))

(defn cursor
  "Create a single-cursor selection at position pos."
  [pos]
  (editor-selection [(sel-range pos)] 0))

(defn selection-main [sel]
  "Get the main (primary) range."
  (nth (:ranges sel) (:main-index sel)))

(defn selection-map
  "Map all ranges through a changeset."
  [sel changes]
  (let [mapped (loop [i 0 result []]
                 (if (>= i (count (:ranges sel)))
                   result
                   (recur (inc i)
                          (conj result (range-map (nth (:ranges sel) i) changes)))))]
    (editor-selection mapped (:main-index sel))))

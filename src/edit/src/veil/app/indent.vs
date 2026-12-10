(ns veil.app.indent
  "Indent-guide computation for the Veil editor.

   For each line, returns the set of column positions where a vertical
   indent guide should be drawn. A 2-space indent width is used by
   convention; tabs are treated as 2 columns.

   Phase 19 of the Veil code editor." {:vs/lang true})

;; ── Leading-indent measurement ───────────────────────────────────

(def ^:private INDENT_WIDTH 2)

(defn- leading-indent-cols
  "Count the number of leading-whitespace columns on a line. Tabs
   expand to INDENT_WIDTH."
  [line-text]
  (let [len (.-length line-text)]
    (loop [i 0 cols 0]
      (if (>= i len)
        cols
        (let [c (.slice line-text i (inc i))]
          (cond
            (= " " c)  (recur (inc i) (inc cols))
            (= "\t" c) (recur (inc i) (+ cols INDENT_WIDTH))
            :else cols))))))

;; ── Public API ───────────────────────────────────────────────────

(defn indent-columns
  "Returns a sorted vector of 0-based column positions where indent
   guides should be drawn for this line.

     \"\"               → []
     \"foo\"            → []
     \"  foo\"          → [0]
     \"    foo\"        → [0 2]
     \"      foo\"      → [0 2 4]
     \"    \"           → [0 2]   (whole-line whitespace still guides)

   Columns start at 0; width is INDENT_WIDTH (2)."
  [line-text]
  (let [cols (leading-indent-cols line-text)]
    (if (zero? cols)
      []
      ;; Emit a guide at col C only when a FULL indent block fits at C
      ;; — that is, when C + INDENT_WIDTH ≤ cols. 3 spaces → [0] (one
      ;; complete level), 4 → [0 2], 6 → [0 2 4].
      (loop [col 0 out []]
        (if (> (+ col INDENT_WIDTH) cols)
          out
          (recur (+ col INDENT_WIDTH) (conj out col)))))))

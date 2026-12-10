(ns veil.app.diff
  "Unified-diff parser for the Phase 33.4 side-by-side diff viewer.

   Turns the output of `git diff -- <file>` into a vector of hunks,
   each hunk a vector of {:kind :left-line :right-line :text} rows.

   Kinds:
     :ctx   unchanged (present in both sides)
     :add   only in the new file   (+)
     :del   only in the old file   (-)
     :hdr   a hunk header ('@@ -n,N +m,M @@ …')

   The renderer then lays rows out in two columns — the :del side
   shows on the left with its old line number, the :add side on
   the right with its new line number, and :ctx rows span both
   columns."
  {:vs/lang true}
  (:refer-clojure :exclude [aget]))

(defn parse
  "Parse a unified-diff string into a sequence of hunks. Each hunk
   is {:header 'string' :rows [<row> …]}."
  [diff-text]
  (if (or (nil? diff-text) (= "" diff-text))
    []
    (let [lines (.split diff-text "\n")
          n (.-length lines)]
      (loop [i 0 hunks [] cur nil old-ln 0 new-ln 0]
        (if (>= i n)
          (if cur (conj hunks cur) hunks)
          (let [ln (aget lines i)]
            (cond
              ;; @@ header: parse out old/new starts.
              (.startsWith ln "@@")
              (let [bang (__vs-rt-str-find ln "@@" 2)
                    header (if (some? bang) (.slice ln 0 (+ bang 2)) ln)
                    text (if (some? bang) (.trim (.slice ln (+ bang 2))) "")
                    ;; Match "-OS,OL +NS,NL" — fall back to 0,0 on
                    ;; parse miss.
                    m (.match header (js/RegExp. "-(\\d+)(?:,\\d+)? \\+(\\d+)(?:,\\d+)?"))
                    os (if m (long (js/parseInt (aget m 1) 10)) 1)
                    ns (if m (long (js/parseInt (aget m 2) 10)) 1)
                    out (if cur (conj hunks cur) hunks)
                    nxt {:header header
                         :section text
                         :rows []}]
                (recur (inc i) out nxt os ns))

              ;; File headers — skip.
              (or (.startsWith ln "diff ")
                  (.startsWith ln "index ")
                  (.startsWith ln "--- ")
                  (.startsWith ln "+++ "))
              (recur (inc i) hunks cur old-ln new-ln)

              ;; Inside a hunk: + / - / space
              cur
              (cond
                (.startsWith ln "+")
                (let [row {:kind :add :left-line nil :right-line new-ln :text (.slice ln 1)}]
                  (recur (inc i) hunks (update cur :rows conj row) old-ln (inc new-ln)))

                (.startsWith ln "-")
                (let [row {:kind :del :left-line old-ln :right-line nil :text (.slice ln 1)}]
                  (recur (inc i) hunks (update cur :rows conj row) (inc old-ln) new-ln))

                (.startsWith ln " ")
                (let [row {:kind :ctx :left-line old-ln :right-line new-ln :text (.slice ln 1)}]
                  (recur (inc i) hunks (update cur :rows conj row) (inc old-ln) (inc new-ln)))

                :else
                (recur (inc i) hunks cur old-ln new-ln))

              :else
              (recur (inc i) hunks cur old-ln new-ln))))))))

(defn line-status
  "Given parsed hunks, return a map {new-line-number → :added/:modified/
   :deleted-before} describing how to decorate the gutter of the NEW
   file. :deleted-before is placed at the line where a deletion
   occurred (the line that came AFTER the deleted block).

   Rules:
     - An :add row not preceded by a :del in the same hunk → :added
     - A :del row followed by an :add in the same hunk → :modified
       on the add's right-line (both ends)
     - A :del with no corresponding :add → :deleted-before on the
       next :ctx or :add row's right-line"
  [hunks]
  (loop [h 0 out {}]
    (if (>= h (count hunks))
      out
      (let [rows (:rows (nth hunks h))
            n (count rows)]
        (recur (inc h)
          (loop [i 0 acc out]
            (if (>= i n)
              acc
              (let [r (nth rows i)
                    k (:kind r)]
                (cond
                  (= k :add)
                  (let [prev (when (pos? i) (:kind (nth rows (dec i))))
                        right (:right-line r)]
                    (recur (inc i)
                      (if right
                        (assoc acc right
                          (if (= prev :del) :modified :added))
                        acc)))

                  (= k :del)
                  ;; Only flag :deleted-before if the NEXT row is
                  ;; neither :add (→ modified) nor :del.
                  (let [next-k (when (< (inc i) n) (:kind (nth rows (inc i))))]
                    (if (or (= next-k :add) (= next-k :del))
                      (recur (inc i) acc)
                      (let [next-r (when (< (inc i) n) (nth rows (inc i)))
                            right (when next-r (:right-line next-r))]
                        (recur (inc i)
                          (if right
                            (assoc acc right :deleted-before)
                            acc)))))

                  :else (recur (inc i) acc))))))))))

(defn summary
  "Return {:added N :removed N} count of changed lines across all hunks."
  [hunks]
  (loop [i 0 added 0 removed 0]
    (if (>= i (count hunks))
      {:added added :removed removed}
      (let [rows (:rows (nth hunks i))
            a (loop [j 0 acc 0]
                (if (>= j (count rows))
                  acc
                  (recur (inc j)
                         (if (= :add (:kind (nth rows j))) (inc acc) acc))))
            r (loop [j 0 acc 0]
                (if (>= j (count rows))
                  acc
                  (recur (inc j)
                         (if (= :del (:kind (nth rows j))) (inc acc) acc))))]
        (recur (inc i) (+ added a) (+ removed r))))))

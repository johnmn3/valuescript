(ns veil.heightmap
  "HeightMap — parallel B-tree tracking line heights.

   Mirrors the document structure. Each node stores total pixel height
   of its subtree. Unrendered regions use estimated heights
   (line-count * line-height). Rendered regions store measured heights.

   O(log n) for both heightAtLine and lineAtHeight — enabling instant
   viewport calculation even for million-line files.

   Phase 5 of the Veil code editor." {:vs/lang true})

;; ── Constants ──────────────────────────────────────────────────────

(def ^:const DEFAULT_LINE_HEIGHT 20)
(def ^:const DEFAULT_CHAR_WIDTH 8)

;; ── HeightOracle ───────────────────────────────────────────────────
;; Holds measured constants for height estimation.

(defn make-oracle
  ([] (make-oracle DEFAULT_LINE_HEIGHT DEFAULT_CHAR_WIDTH))
  ([line-height char-width]
   {:line-height line-height
    :char-width char-width}))

(defn estimate-height
  "Estimate pixel height for n lines."
  [oracle n]
  (* (double n) (:line-height oracle)))

;; ── HeightMap nodes ────────────────────────────────────────────────
;; Two types: :hm-gap (unrendered, estimated) and :hm-block (rendered, measured)

(defn make-gap
  "Unrendered region: height estimated from line count."
  [line-count oracle]
  {:type :hm-gap
   :lines line-count
   :height (estimate-height oracle line-count)})

(defn make-block
  "Rendered line with measured height."
  [height]
  {:type :hm-block
   :lines 1
   :height height})

(defn make-branch
  "Internal node aggregating children."
  [children]
  (let [total-lines (loop [i 0 n 0]
                      (if (>= i (count children))
                        n
                        (recur (inc i) (+ n (:lines (nth children i))))))
        total-height (loop [i 0 h 0.0]
                       (if (>= i (count children))
                         h
                         (recur (inc i) (+ h (:height (nth children i))))))]
    {:type :hm-branch
     :lines total-lines
     :height total-height
     :children children}))

;; ── Construction ───────────────────────────────────────────────────

(defn heightmap-for-doc
  "Create a HeightMap for a document with n lines.
   All lines start as a single estimated gap."
  [line-count oracle]
  (make-gap line-count oracle))

;; ── Queries ────────────────────────────────────────────────────────

(defn height-at-line
  "Pixel offset of line n (1-based). O(log n) for branched maps."
  [hm n]
  (case (:type hm)
    :hm-gap
    (* (dec n) (/ (double (:height hm)) (max 1 (:lines hm))))

    :hm-block
    0.0

    :hm-branch
    (loop [i 0 line-acc 0 px-acc 0.0]
      (if (>= i (count (:children hm)))
        px-acc
        (let [child (nth (:children hm) i)
              child-lines (:lines child)]
          (if (> (+ line-acc child-lines) (dec n))
            ;; Target line is in this child
            (+ px-acc (height-at-line child (- n line-acc)))
            (recur (inc i)
                   (+ line-acc child-lines)
                   (+ px-acc (:height child)))))))))

(defn line-at-height
  "Line number (1-based) at pixel offset px. O(log n)."
  [hm px]
  (case (:type hm)
    :hm-gap
    (let [per-line (/ (double (:height hm)) (max 1 (:lines hm)))]
      (min (:lines hm) (+ 1 (int (/ (max 0 px) (max 0.01 per-line))))))

    :hm-block
    1

    :hm-branch
    (loop [i 0 line-acc 0 px-acc 0.0]
      (if (>= i (count (:children hm)))
        (+ line-acc 1)
        (let [child (nth (:children hm) i)
              child-height (:height child)]
          (if (> (+ px-acc child-height) px)
            ;; Target is in this child
            (+ line-acc (line-at-height child (- px px-acc)))
            (recur (inc i)
                   (+ line-acc (:lines child))
                   (+ px-acc child-height))))))))

(defn total-height
  "Total pixel height of the document."
  [hm]
  (:height hm))

(defn total-lines
  "Total lines in the height map."
  [hm]
  (:lines hm))

;; ── Updates ────────────────────────────────────────────────────────

(defn update-line-heights
  "Update specific line heights from measured values.
   measured: vector of {:line n :height px} maps.
   Returns new HeightMap."
  [hm measured oracle]
  (if (empty? measured)
    hm
    ;; For a gap, split into gap + blocks + gap
    (case (:type hm)
      :hm-gap
      (let [;; Sort measurements by line number
            sorted (sort-by (fn [m] (:line m)) measured)
            ;; Build children: interleave gaps and measured blocks
            children
            (loop [i 0 line 1 result []]
              (if (>= i (count sorted))
                ;; Trailing gap
                (let [remaining (- (:lines hm) (dec line))]
                  (if (pos? remaining)
                    (conj result (make-gap remaining oracle))
                    result))
                (let [m (nth sorted i)
                      ml (:line m)
                      ;; Gap before this measurement
                      gap-lines (- ml line)]
                  (recur (inc i) (inc ml)
                         (-> result
                             (#(if (pos? gap-lines)
                                 (conj % (make-gap gap-lines oracle))
                                 %))
                             (conj (make-block (:height m))))))))]
        (if (<= (count children) 1)
          (if (empty? children)
            hm
            (nth children 0))
          (make-branch children)))

      :hm-block
      ;; Single block — update its height if measured
      (if (pos? (count measured))
        (make-block (:height (nth measured 0)))
        hm)

      :hm-branch
      ;; Distribute measurements to children
      (let [new-children
            (loop [ci 0 line-acc 0 mi 0 result []]
              (if (>= ci (count (:children hm)))
                result
                (let [child (nth (:children hm) ci)
                      child-lines (:lines child)
                      child-start (inc line-acc)
                      child-end (+ line-acc child-lines)
                      ;; Collect measurements for this child
                      child-measured
                      (loop [j mi cms []]
                        (if (or (>= j (count measured))
                                (> (:line (nth measured j)) child-end))
                          cms
                          (let [m (nth measured j)]
                            (if (>= (:line m) child-start)
                              (recur (inc j)
                                     (conj cms {:line (- (:line m) line-acc)
                                                :height (:height m)}))
                              (recur (inc j) cms)))))
                      mi' (+ mi (count child-measured))
                      new-child (if (empty? child-measured)
                                  child
                                  (update-line-heights child child-measured oracle))]
                  (recur (inc ci) child-end mi' (conj result new-child)))))]
        (make-branch new-children)))))

;; ── Document change adaptation ─────────────────────────────────────

(defn heightmap-for-change
  "Adapt HeightMap after a document change.
   old-lines: line count before change.
   new-lines: line count after change.
   from-line: first changed line (1-based).
   to-line: last changed line (1-based) in old doc."
  [hm old-lines new-lines from-line to-line oracle]
  ;; Simplified: rebuild as a single gap for now.
  ;; A production impl would splice the HeightMap at the change boundaries.
  (make-gap new-lines oracle))

;; ── Viewport calculation ───────────────────────────────────────────

(def ^:const VIEWPORT_MARGIN 1000)  ;; px above/below visible area

(defn compute-viewport
  "Compute the viewport range {from-line, to-line} for rendering.
   scroll-top: current scroll position in px.
   client-height: visible area height in px."
  [hm scroll-top client-height]
  (let [top-line (line-at-height hm (max 0 (- scroll-top VIEWPORT_MARGIN)))
        bot-line (line-at-height hm (+ scroll-top client-height VIEWPORT_MARGIN))
        max-line (total-lines hm)]
    {:from (max 1 top-line)
     :to (min max-line bot-line)}))

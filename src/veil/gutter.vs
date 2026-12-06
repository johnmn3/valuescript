(ns veil.gutter
  "Line number gutter + custom markers.

   The gutter renders line numbers and optional markers (breakpoints,
   git-diff indicators, fold toggles, etc.) alongside the editor content.
   Only lines in the current viewport are rendered.

   Phase 12 of the Veil code editor." {:vs/lang true}
  (:require [veil.heightmap :as hm]))

;; ── Gutter marker constructors ────────────────────────────────────

(defn make-marker
  "Create a gutter marker.
   line: 1-based line number.
   css-class: CSS class for styling.
   content: string content to display (e.g. a bullet, icon char)."
  [line css-class content]
  {:type :gutter-marker
   :line line
   :class css-class
   :content content})

;; ── Line number gutter ────────────────────────────────────────────

(defn line-numbers
  "Produce hiccup for line number gutter within a viewport.
   viewport: {:from n :to m} — 1-based inclusive line range.
   Returns [:div.veil-line-numbers [:div line-num] ...]."
  [viewport]
  (let [from-line (:from viewport)
        to-line (:to viewport)]
    (loop [ln from-line acc [:div {:class "veil-line-numbers"}]]
      (if (> ln to-line)
        acc
        (recur (inc ln)
               (conj acc [:div {:class "veil-line-number"} (str ln)]))))))

;; ── Custom gutter markers ─────────────────────────────────────────

(defn- collect-markers-for-line
  "Collect all markers for a specific line number.
   Returns a vector of markers."
  [markers line]
  (loop [i 0 acc []]
    (if (>= i (count markers))
      acc
      (let [m (nth markers i)]
        (if (= line (:line m))
          (recur (inc i) (conj acc m))
          (recur (inc i) acc))))))

(defn gutter-markers
  "Produce hiccup for custom gutter markers within a viewport.
   markers: vector of gutter-marker maps.
   viewport: {:from n :to m} — 1-based inclusive line range.
   Returns [:div.veil-gutter-markers [:div marker-content] ...]."
  [markers viewport]
  (let [from-line (:from viewport)
        to-line (:to viewport)]
    (loop [ln from-line acc [:div {:class "veil-gutter-markers"}]]
      (if (> ln to-line)
        acc
        (let [line-markers (collect-markers-for-line markers ln)]
          (if (empty? line-markers)
            (recur (inc ln)
                   (conj acc [:div {:class "veil-gutter-marker-slot"} ""]))
            (let [first-marker (nth line-markers 0)]
              (recur (inc ln)
                     (conj acc [:div {:class (str "veil-gutter-marker-slot " (:class first-marker))}
                                 (:content first-marker)])))))))))

;; ── Combined gutter rendering ─────────────────────────────────────

(defn render-gutters
  "Render the complete gutter column: line numbers + custom markers.
   viewport: {:from n :to m}.
   markers: vector of gutter-marker maps (can be empty).
   Returns [:div.veil-gutters line-numbers-hiccup markers-hiccup]."
  [viewport markers]
  (let [ln-hiccup (line-numbers viewport)
        mk-hiccup (if (empty? markers)
                    nil
                    (gutter-markers markers viewport))]
    (if mk-hiccup
      [:div {:class "veil-gutters"} ln-hiccup mk-hiccup]
      [:div {:class "veil-gutters"} ln-hiccup])))

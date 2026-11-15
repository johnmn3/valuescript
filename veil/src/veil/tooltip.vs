(ns veil.tooltip
  "Tooltip positioning — tooltips at document positions.

   Tooltips appear at document positions for hover info, autocomplete
   popups, parameter hints, etc. Each tooltip has a document position,
   a content-fn that produces hiccup given a view, and an above? flag
   indicating whether the tooltip appears above or below the position.

   Phase 12 of the Veil code editor." {:vs/lang true})

;; ── Tooltip constructors ──────────────────────────────────────────

(defn make-tooltip
  "Create a tooltip descriptor.
   pos: document offset where the tooltip is anchored.
   content-fn: (fn [view] hiccup) — produces the tooltip content.
   above?: true to show above the position, false for below."
  [pos content-fn above?]
  {:type :tooltip
   :pos pos
   :content-fn content-fn
   :above above?})

;; ── Tooltip rendering ─────────────────────────────────────────────

(defn tooltip-hiccup
  "Render a tooltip as positioned hiccup.
   Returns a [:div.veil-tooltip ...] element with positioning data."
  [tooltip view]
  (let [content-fn (:content-fn tooltip)
        content (content-fn view)
        pos (:pos tooltip)
        above (:above tooltip)]
    [:div {:class (if above
                    "veil-tooltip veil-tooltip-above"
                    "veil-tooltip veil-tooltip-below")
           :data-pos pos}
      content]))

(defn tooltips-hiccup
  "Render a vector of tooltips as hiccup.
   Returns a vector of tooltip hiccup elements."
  [tooltips view]
  (loop [i 0 acc []]
    (if (>= i (count tooltips))
      acc
      (let [tt (nth tooltips i)]
        (recur (inc i) (conj acc (tooltip-hiccup tt view)))))))

(ns veil.panel
  "Panel system — UI regions above or below the editor content.

   Panels are used for search bars, lint panels, breadcrumbs, etc.
   Each panel has a key (for identity), a dom-fn that produces hiccup
   given a view, and a top? flag indicating whether it goes above or
   below the editor content.

   Phase 12 of the Veil code editor." {:vs/lang true})

;; ── Panel constructors ────────────────────────────────────────────

(defn make-panel
  "Create a panel descriptor.
   key: string identifying this panel (e.g. \"search\", \"lint\").
   dom-fn: (fn [view] hiccup) — produces the panel's hiccup.
   top?: true for above editor, false for below."
  [key dom-fn top?]
  {:type :panel
   :key key
   :dom-fn dom-fn
   :top top?})

;; ── Panel rendering ───────────────────────────────────────────────

(defn- collect-panels
  "Split panels into {:top [...] :bottom [...]} vectors."
  [panels]
  (loop [i 0 top-acc [] bot-acc []]
    (if (>= i (count panels))
      {:top top-acc :bottom bot-acc}
      (let [p (nth panels i)]
        (if (:top p)
          (recur (inc i) (conj top-acc p) bot-acc)
          (recur (inc i) top-acc (conj bot-acc p)))))))

(defn panels-hiccup
  "Render all panels as hiccup, grouped by position.
   Returns {:top [hiccup...] :bottom [hiccup...]}."
  [panels view]
  (let [grouped (collect-panels panels)
        render-group (fn [group]
                       (loop [i 0 acc []]
                         (if (>= i (count group))
                           acc
                           (let [p (nth group i)
                                 dom-fn (:dom-fn p)
                                 hiccup (dom-fn view)]
                             (recur (inc i)
                                    (conj acc [:div {:class "veil-panel"
                                                     :data-panel-key (:key p)}
                                                hiccup]))))))]
    {:top (render-group (:top grouped))
     :bottom (render-group (:bottom grouped))}))

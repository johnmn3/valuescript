(ns veil.view
  "EditorView — virtual viewport + Replicant rendering.

   Only renders visible lines. HeightMap estimates heights for
   unrendered content. Scroll events trigger viewport recalculation.
   Replicant diffs the hiccup and patches only changed DOM nodes.

   Phase 5 of the Veil code editor." {:vs/lang true}
  (:require [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.facet :as fac]
            [veil.rangeset :as rs]
            [veil.heightmap :as hm]))

;; ── Viewport ───────────────────────────────────────────────────────

(defn- css-px
  "A pixel height as CSS text, printed as the JavaScript number this view was
   written against printed it: an integral double without its \".0\"."
  [n]
  (str (if (and (float? n) (< -9.007199254740992E15 n 9.007199254740992E15) (== n (double (long n)))) (long n) n) "px"))

(defn- render-line
  "Render a single line as hiccup. Returns [:div.veil-line ...]."
  [doc line-num decos]
  (let [line (t/text-line doc line-num)
        text (:text line)]
    ;; TODO: apply decorations to split text into spans
    ;; For now, render as plain text
    [:div {:class "veil-line" :data-line line-num}
      (if (= "" text) "\u200b" text)]))  ;; zero-width space for empty lines

(defn render-viewport
  "Render the visible portion of the document as hiccup.
   Returns the complete editor hiccup tree."
  [state viewport height-map decos]
  (let [doc (:doc state)
        total-h (hm/total-height height-map)
        from (:from viewport)
        to   (:to viewport)
        top-px (hm/height-at-line height-map from)
        bot-px (- total-h (hm/height-at-line height-map (inc to)))
        ;; Build line elements
        lines (loop [n from result []]
                (if (> n to)
                  result
                  (recur (inc n) (conj result (render-line doc n decos)))))]
    [:div {:class "veil-editor"}
      [:div {:class "veil-scroller"}
        [:div {:class "veil-spacer-top"
               :style (str "height:" (css-px top-px))}]
        (into [:div {:class "veil-content"
                     :contenteditable "true"
                     :spellcheck "false"}]
              lines)
        [:div {:class "veil-spacer-bottom"
               :style (str "height:" (css-px (max 0 bot-px)))}]]]))

(defn render-gutter
  "Render line number gutter for the viewport."
  [viewport]
  (let [from (:from viewport)
        to   (:to viewport)]
    (into [:div {:class "veil-gutters"}]
          (loop [n from result []]
            (if (> n to)
              result
              (recur (inc n)
                     (conj result
                       [:div {:class "veil-gutter-line"} (str n)])))))))

;; ── EditorView ─────────────────────────────────────────────────────

(defn create-view
  "Create an editor view state map.
   state: EditorState.
   Returns a view map (not mounted to DOM — that's the caller's job)."
  [state]
  (let [oracle (hm/make-oracle)
        doc (:doc state)
        line-count (t/text-lines doc)
        height-map (hm/heightmap-for-doc line-count oracle)
        viewport (hm/compute-viewport height-map 0 600)]  ;; default 600px
    {:type :editor-view
     :state state
     :oracle oracle
     :height-map height-map
     :viewport viewport
     :scroll-top 0
     :client-height 600
     :decos (rs/empty-range-set)}))

(defn view-state [view] (:state view))
(defn view-viewport [view] (:viewport view))
(defn view-height-map [view] (:height-map view))

(defn- selection-only?
  "is specs one spec that sets the selection and changes no text?"
  [specs]
  (let [spec (first specs)]
    (and (nil? (next specs)) (some? (:selection spec)) (nil? (:from spec)) (nil? (:changes spec)))))

(defn view-dispatch
  "Apply change specs to the view, producing a new view with updated
   state, height-map, and viewport."
  [view & specs]
  (if (selection-only? specs)
    ;; a cursor move: what the transaction below answers for it — the state
    ;; with this selection, the same doc, so the same height-map and viewport —
    ;; without building the transaction (a compiled program never frees one)
    (assoc view :state (assoc (:state view) :selection (:selection (first specs))))
    (let [old-state (:state view)
          new-state (apply st/dispatch old-state specs)
          old-lines (t/text-lines (:doc old-state))
          new-lines (t/text-lines (:doc new-state))
          oracle (:oracle view)
          new-hm (if (= old-lines new-lines)
                   (:height-map view)
                   (hm/heightmap-for-change
                     (:height-map view) old-lines new-lines 1 old-lines oracle))
          new-vp (hm/compute-viewport new-hm (:scroll-top view) (:client-height view))]
      (assoc view
        :state new-state
        :height-map new-hm
        :viewport new-vp))))

(defn view-scroll
  "Update the view after a scroll event."
  [view scroll-top]
  (let [new-vp (hm/compute-viewport
                 (:height-map view) scroll-top (:client-height view))]
    (assoc view
      :scroll-top scroll-top
      :viewport new-vp)))

(defn view-resize
  "Update the view after a resize event."
  [view client-height]
  (let [new-vp (hm/compute-viewport
                 (:height-map view) (:scroll-top view) client-height)]
    (assoc view
      :client-height client-height
      :viewport new-vp)))

(defn view-measure
  "Update the height-map with measured line heights.
   measured: vector of {:line n :height px}."
  [view measured]
  (let [new-hm (hm/update-line-heights
                 (:height-map view) measured (:oracle view))
        new-vp (hm/compute-viewport
                 new-hm (:scroll-top view) (:client-height view))]
    (assoc view
      :height-map new-hm
      :viewport new-vp)))

(defn view-hiccup
  "Produce the complete hiccup tree for the current view state."
  [view]
  (render-viewport (:state view) (:viewport view)
                   (:height-map view) (:decos view)))

(ns veil.mobile
  "Mobile + Accessibility support.

   Touch event handling, ARIA attributes, screen reader announcements.
   Phase 17 of the Veil code editor." {:vs/lang true})

;; ── Touch → mouse event translation ───────────────────────────────

(defn touch->click
  "Convert a touch event to a click position event.
   touch: {:x px :y px :target-rect {:left :top}}"
  [touch]
  {:type :click
   :x (- (:x touch) (get-in touch [:target-rect :left]))
   :y (- (:y touch) (get-in touch [:target-rect :top]))})

(defn touch->drag-start [touch]
  {:type :drag-start
   :x (- (:x touch) (get-in touch [:target-rect :left]))
   :y (- (:y touch) (get-in touch [:target-rect :top]))})

(defn touch->drag-move [touch]
  {:type :drag-move
   :x (- (:x touch) (get-in touch [:target-rect :left]))
   :y (- (:y touch) (get-in touch [:target-rect :top]))})

;; ── ARIA attributes ────────────────────────────────────────────────

(defn editor-aria
  "ARIA attributes for the editor content area."
  [state]
  {:role "textbox"
   :aria-multiline "true"
   :aria-label "Code editor"
   :aria-readonly "false"})

(defn line-aria
  "ARIA attributes for a line element."
  [line-num total-lines]
  {:role "presentation"
   :aria-posinset (str line-num)
   :aria-setsize (str total-lines)})

;; ── Screen reader announcements ────────────────────────────────────

(defn announce
  "Create a screen reader announcement hiccup element."
  [message]
  [:div {:class "veil-sr-announce"
         :role "status"
         :aria-live "polite"
         :aria-atomic "true"
         :style "position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0,0,0,0)"}
    message])

(defn cursor-announcement
  "Announce cursor position for screen readers."
  [line-num col]
  (announce (str "Line " line-num ", Column " col)))

;; ── Mobile viewport ────────────────────────────────────────────────

(defn virtual-keyboard-visible?
  "Estimate if virtual keyboard is visible (viewport height shrank)."
  [original-height current-height]
  (< current-height (* 0.75 original-height)))

(defn adjust-for-keyboard
  "Adjust editor height when virtual keyboard appears."
  [editor-height original-vh current-vh]
  (if (virtual-keyboard-visible? original-vh current-vh)
    current-vh
    editor-height))

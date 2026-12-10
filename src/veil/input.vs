(ns veil.input
  "Input handling — keyboard, IME, mouse → change specs.

   Translates browser DOM events into editor change specs and
   selection updates. Two input modes:
   1. EditContext API (modern, Chrome 126+) — programmatic text input
   2. contentEditable + MutationObserver (fallback)

   This module defines the event→change translation logic. The actual
   DOM wiring happens in the browser peer (Phase 16).

   Phase 6 of the Veil code editor." {:vs/lang true}
  (:require [veil.text :as t]
            [veil.selection :as sel]
            [veil.commands :as cmd]
            [veil.keymap :as km]))

;; ── Key event → change spec ────────────────────────────────────────

(defn key-event->spec
  "Convert a keyboard event map to a change spec or nil.
   event: {:key str :ctrl bool :shift bool :alt bool :meta bool :code str}
   Returns a change spec map or nil (for non-input keys)."
  [state event]
  (let [key-str (:key event)
        main (sel/selection-main (:selection state))
        from (:from main)
        to (:to main)]
    (cond
      ;; Single printable character (not modified by Ctrl/Meta)
      (and (= 1 (.-length key-str))
           (not (:ctrl event))
           (not (:meta event)))
      {:from from :to to :insert key-str}

      ;; Enter/Return
      (or (= key-str "Enter") (= key-str "Return"))
      {:from from :to to :insert "\n"}

      ;; Tab
      (= key-str "Tab")
      {:from from :to to :insert "  "}  ;; 2-space indent

      ;; Everything else handled by keymap (arrows, backspace, etc.)
      :else nil)))

;; ── Text input event (from EditContext or input event) ─────────────

(defn text-input->spec
  "Convert a text input event to a change spec.
   text: the inserted text string.
   state: current EditorState."
  [state text]
  (let [main (sel/selection-main (:selection state))
        from (:from main)
        to (:to main)]
    {:from from :to to :insert text}))

;; ── Composition (IME) events ───────────────────────────────────────

(defn composition-start
  "Mark the start of an IME composition.
   Returns composition state map."
  [state]
  (let [main (sel/selection-main (:selection state))]
    {:composing true
     :from (:from main)
     :to (:to main)
     :text ""}))

(defn composition-update
  "Update composition with new preview text.
   comp-state: from composition-start.
   text: current composition text."
  [comp-state text]
  (assoc comp-state :text text))

(defn composition-end
  "End composition, produce final change spec.
   comp-state: from composition-start/update.
   final-text: the committed text."
  [comp-state final-text]
  {:from (:from comp-state)
   :to (:to comp-state)
   :insert final-text})

;; ── Mouse events ───────────────────────────────────────────────────

(defn click->selection
  "Convert a click position to a selection.
   pos: character offset in the document (computed from coordinates).
   shift?: whether shift is held (extend selection)."
  ([pos] (sel/cursor pos))
  ([pos shift? anchor]
   (if shift?
     (sel/editor-selection [(sel/sel-range anchor pos)])
     (sel/cursor pos))))

(defn- clamp [n lo hi]
  (max lo (min hi n)))

(defn coords->pos
  "Convert pixel coordinates to a document position.
   x, y: pixel coordinates relative to editor content.
   view: EditorView map.
   Returns character offset (approximate — exact requires DOM measurement)."
  [x y view]
  (let [hm (:height-map view)
        oracle (:oracle view)
        line-height (:line-height oracle)
        char-width (:char-width oracle)
        ;; Which line?
        line-n (clamp
                 (+ (:from (:viewport view))
                    (int (/ (max 0 y) (max 1 line-height))))
                 1
                 (t/text-lines (:doc (:state view))))
        ;; Which column? (a column is a character; offsets count bytes)
        line (t/text-line (:doc (:state view)) line-n)
        col (t/column-offset (:text line)
                             (int (/ (max 0 x) (max 1 char-width))))]
    (+ (:from line) col)))

;; ── Drag selection ─────────────────────────────────────────────────

(defn drag-start
  "Start a drag selection. Returns drag state."
  [pos]
  {:dragging true :anchor pos :head pos})

(defn drag-move
  "Update drag selection with new mouse position."
  [drag-state pos]
  (assoc drag-state :head pos))

(defn drag-end
  "End drag, produce selection."
  [drag-state]
  (sel/editor-selection
    [(sel/sel-range (:anchor drag-state) (:head drag-state))]))

;; ── Clipboard ──────────────────────────────────────────────────────

(defn cut->spec
  "Produce change spec for cut (delete selection, return cut text).
   Returns {:spec change-spec :text cut-text} or nil if no selection."
  [state]
  (let [main (sel/selection-main (:selection state))]
    (when (not (sel/range-empty? main))
      {:spec {:from (:from main) :to (:to main) :insert ""}
       :text (t/text-slice (:doc state) (:from main) (:to main))})))

(defn paste->spec
  "Produce change spec for paste."
  [state text]
  (text-input->spec state text))

;; ── Input controller ───────────────────────────────────────────────
;; Bundles event processing with keymap dispatch.

(defn process-key-event
  "Process a keyboard event. Returns [handled? new-view] or [false view spec].
   Tries keymap first, then falls back to character input."
  [view keymaps event]
  (let [[handled result] (km/dispatch-key view event keymaps)]
    (if handled
      [true result]
      ;; Try as text input
      (let [state (:state view)
            spec (key-event->spec state event)]
        (if spec
          [true spec]
          [false view])))))

(ns veil.peer-editor
  "Peer Integration — `vs edit` command.

   Wires EditorView into the existing PeerServer/PeerClient/SyncEngine
   infrastructure. Opens the editor in a browser, same pattern as
   `vs inspect`.

   Phase 16 of the Veil code editor." {:vs/lang true}
  (:require [veil.text :as t]
            [veil.changeset :as cs]
            [veil.state :as st]
            [veil.view :as v]
            [veil.commands :as cmd]
            [veil.keymap :as km]))

;; ── Editor configuration ───────────────────────────────────────────

(defn default-editor-config
  "Create default editor configuration for `vs edit`."
  []
  {:keymap (km/default-keymap
             {:cursor-left cmd/cursor-char-left
              :cursor-right cmd/cursor-char-right
              :cursor-up cmd/cursor-line-up
              :cursor-down cmd/cursor-line-down
              :line-start cmd/cursor-line-start
              :line-end cmd/cursor-line-end
              :doc-start cmd/cursor-doc-start
              :doc-end cmd/cursor-doc-end
              :backspace cmd/delete-char-backward
              :delete cmd/delete-char-forward
              :newline cmd/insert-newline})
   :tab-size 2
   :theme :dark})

;; ── Editor state for peer sync ─────────────────────────────────────

(defn create-editor
  "Create the initial editor state for a file.
   text: file content as string.
   path: file path (for display).
   Returns editor map suitable for atom storage."
  [text path]
  (let [state (st/create-state text)
        view (v/create-view state)
        config (default-editor-config)
        history (cmd/empty-history)]
    {:type :peer-editor
     :view view
     :config config
     :history history
     :file-path path
     :dirty false}))

(defn editor-view [editor] (:view editor))
(defn editor-text [editor] (t/text->string (:doc (:state (:view editor)))))
(defn editor-dirty? [editor] (:dirty editor))
(defn editor-path [editor] (:file-path editor))

;; ── Editor operations ──────────────────────────────────────────────

(defn editor-dispatch
  "Apply a change to the editor. Returns new editor."
  [editor spec]
  (let [view (:view editor)
        history (:history editor)
        timestamp (System/currentTimeMillis)
        ;; Apply the change
        new-view (v/view-dispatch view spec)
        ;; Track in history
        old-state (:state view)
        tr (st/update-state old-state spec)
        changes (:changes tr)
        inverse (cs/invert changes (:doc old-state))
        new-history (cmd/history-push history changes inverse timestamp)]
    (assoc editor
      :view new-view
      :history new-history
      :dirty true)))

(defn editor-undo
  "Undo the last change."
  [editor]
  (let [[new-view new-hist] (cmd/undo (:view editor) (:history editor))]
    (assoc editor :view new-view :history new-hist)))

(defn editor-redo
  "Redo the last undone change."
  [editor]
  (let [[new-view new-hist] (cmd/redo (:view editor) (:history editor))]
    (assoc editor :view new-view :history new-hist)))

(defn editor-handle-key
  "Handle a keyboard event. Returns new editor or same if unhandled."
  [editor event]
  (let [keymaps [(:keymap (:config editor))]
        view (:view editor)
        [handled result] (km/dispatch-key view event keymaps)]
    (if handled
      (assoc editor :view result :dirty true)
      editor)))

(defn editor-scroll
  "Handle scroll event."
  [editor scroll-top]
  (assoc editor :view (v/view-scroll (:view editor) scroll-top)))

(defn editor-resize
  "Handle resize event."
  [editor client-height]
  (assoc editor :view (v/view-resize (:view editor) client-height)))

;; ── Hiccup rendering ───────────────────────────────────────────────

(defn editor-hiccup
  "Render the complete editor UI as hiccup."
  [editor]
  (let [view (:view editor)
        path (:file-path editor)
        dirty (:dirty editor)]
    [:div {:class "veil-app"}
      ;; Title bar
      [:div {:class "veil-titlebar"}
        [:span {:class "veil-filename"} (or path "untitled")]
        (when dirty [:span {:class "veil-dirty"} " [modified]"])]
      ;; Editor view
      (v/view-hiccup view)
      ;; Status bar
      [:div {:class "veil-statusbar"}
        (let [state (:state view)
              main (nth (:ranges (:selection state)) 0)
              pos (:from main)
              line (t/text-line-at (:doc state) pos)
              line-num (loop [n 1]
                         (let [ln (t/text-line (:doc state) n)]
                           (if (and (<= (:from ln) pos) (<= pos (:to ln)))
                             n
                             (recur (inc n)))))
              col (inc (- pos (:from line)))]
          [:span {:class "veil-cursor-info"}
            (str "Ln " line-num ", Col " col)])]]))

;; ── Peer server app factory ────────────────────────────────────────
;; Returns the app-state map structure for PeerServer.

(defn make-peer-app
  "Create the peer app state for `vs edit`.
   text: file content. path: file path."
  [text path]
  (let [editor (create-editor text path)]
    {:type :veil-peer-app
     :editor editor}))

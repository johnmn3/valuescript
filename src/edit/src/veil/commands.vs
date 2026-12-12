(ns veil.commands
  "Editing commands + undo/redo history.

   Commands are functions (view → view). History is a StateField
   tracking inverse changesets for undo/redo.

   Phase 8 of the Veil code editor."
  (:require [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]
            [veil.state :as st]
            [veil.facet :as fac]
            [veil.view :as v]))

;; ── Cursor movement commands ───────────────────────────────────────

(defn cursor-char-left
  "Move cursor one character left."
  [view]
  (let [state (v/view-state view)
        main (sel/selection-main (:selection state))
        pos (sel/range-head main)
        new-pos (max 0 (dec pos))]
    (v/view-dispatch view
      {:selection (sel/cursor new-pos)})))

(defn cursor-char-right
  "Move cursor one character right."
  [view]
  (let [state (v/view-state view)
        main (sel/selection-main (:selection state))
        pos (sel/range-head main)
        doc-len (t/text-length (:doc state))
        new-pos (min doc-len (inc pos))]
    (v/view-dispatch view
      {:selection (sel/cursor new-pos)})))

(defn cursor-line-up
  "Move cursor one line up."
  [view]
  (let [state (v/view-state view)
        doc (:doc state)
        main (sel/selection-main (:selection state))
        pos (sel/range-head main)
        line (t/text-line-at doc pos)
        line-num (loop [n 1]
                   (let [l (t/text-line doc n)]
                     (if (and (<= (:from l) pos) (<= pos (:to l)))
                       n
                       (recur (inc n)))))
        col (- pos (:from line))]
    (if (<= line-num 1)
      view  ;; already at first line
      (let [prev-line (t/text-line doc (dec line-num))
            new-col (min col (vs.core/byte-count (:text prev-line)))
            new-pos (+ (:from prev-line) new-col)]
        (v/view-dispatch view {:selection (sel/cursor new-pos)})))))

(defn cursor-line-down
  "Move cursor one line down."
  [view]
  (let [state (v/view-state view)
        doc (:doc state)
        total (t/text-lines doc)
        main (sel/selection-main (:selection state))
        pos (sel/range-head main)
        line (t/text-line-at doc pos)
        line-num (loop [n 1]
                   (let [l (t/text-line doc n)]
                     (if (and (<= (:from l) pos) (<= pos (:to l)))
                       n
                       (recur (inc n)))))
        col (- pos (:from line))]
    (if (>= line-num total)
      view  ;; already at last line
      (let [next-line (t/text-line doc (inc line-num))
            new-col (min col (vs.core/byte-count (:text next-line)))
            new-pos (+ (:from next-line) new-col)]
        (v/view-dispatch view {:selection (sel/cursor new-pos)})))))

(defn cursor-line-start
  "Move cursor to start of current line."
  [view]
  (let [state (v/view-state view)
        main (sel/selection-main (:selection state))
        pos (sel/range-head main)
        line (t/text-line-at (:doc state) pos)]
    (v/view-dispatch view {:selection (sel/cursor (:from line))})))

(defn cursor-line-end
  "Move cursor to end of current line."
  [view]
  (let [state (v/view-state view)
        main (sel/selection-main (:selection state))
        pos (sel/range-head main)
        line (t/text-line-at (:doc state) pos)]
    (v/view-dispatch view {:selection (sel/cursor (:to line))})))

(defn cursor-doc-start
  "Move cursor to start of document."
  [view]
  (v/view-dispatch view {:selection (sel/cursor 0)}))

(defn cursor-doc-end
  "Move cursor to end of document."
  [view]
  (let [doc-len (t/text-length (:doc (v/view-state view)))]
    (v/view-dispatch view {:selection (sel/cursor doc-len)})))

;; ── Editing commands ───────────────────────────────────────────────

(defn insert-text
  "Insert text at the current cursor position."
  [view text]
  (let [state (v/view-state view)
        main (sel/selection-main (:selection state))
        from (:from main)
        to (:to main)]
    (v/view-dispatch view {:from from :to to :insert text})))

(defn delete-char-backward
  "Delete one character before cursor (backspace)."
  [view]
  (let [state (v/view-state view)
        main (sel/selection-main (:selection state))
        from (:from main)
        to (:to main)]
    (if (not (sel/range-empty? main))
      ;; Delete selection
      (v/view-dispatch view {:from from :to to :insert ""})
      ;; Delete char before cursor
      (when (pos? from)
        (v/view-dispatch view {:from (dec from) :to from :insert ""})))))

(defn delete-char-forward
  "Delete one character after cursor (delete key)."
  [view]
  (let [state (v/view-state view)
        doc (:doc state)
        main (sel/selection-main (:selection state))
        from (:from main)
        to (:to main)]
    (if (not (sel/range-empty? main))
      (v/view-dispatch view {:from from :to to :insert ""})
      (when (< to (t/text-length doc))
        (v/view-dispatch view {:from to :to (inc to) :insert ""})))))

(defn insert-newline
  "Insert a newline at cursor."
  [view]
  (insert-text view "\n"))

;; ── History (Undo/Redo) ────────────────────────────────────────────

(def ^:const MAX_HISTORY 500)
(def ^:const GROUP_DELAY_MS 500)

(defn- make-history-entry [changes inverse-changes timestamp]
  {:changes changes
   :inverse inverse-changes
   :timestamp timestamp})

(defn empty-history []
  {:undo-stack []
   :redo-stack []
   :last-timestamp 0})

(defn history-push
  "Push a change onto the undo stack. Groups changes within GROUP_DELAY_MS."
  [hist changes inverse-changes timestamp]
  (let [stack (:undo-stack hist)
        ;; Group with previous if within delay
        grouped (if (and (pos? (count stack))
                         (< (- timestamp (:last-timestamp hist)) GROUP_DELAY_MS))
                  ;; Merge with top of stack
                  (let [top (peek stack)
                        merged-changes (cs/compose (:changes top) changes)
                        merged-inverse (cs/compose inverse-changes (:inverse top))]
                    (conj (pop stack)
                          (make-history-entry merged-changes merged-inverse timestamp)))
                  ;; New entry
                  (let [new-stack (conj stack
                                       (make-history-entry changes inverse-changes timestamp))]
                    ;; Cap at MAX_HISTORY
                    (if (> (count new-stack) MAX_HISTORY)
                      (subvec new-stack 1)
                      new-stack)))]
    (assoc hist
      :undo-stack grouped
      :redo-stack []  ;; Clear redo on new change
      :last-timestamp timestamp)))

(defn history-undo
  "Pop from undo stack, push to redo stack.
   Returns [new-history, inverse-changeset] or nil if nothing to undo."
  [hist]
  (when (pos? (count (:undo-stack hist)))
    (let [entry (peek (:undo-stack hist))
          new-hist (assoc hist
                     :undo-stack (pop (:undo-stack hist))
                     :redo-stack (conj (:redo-stack hist) entry))]
      [new-hist (:inverse entry)])))

(defn history-redo
  "Pop from redo stack, push to undo stack.
   Returns [new-history, changeset] or nil if nothing to redo."
  [hist]
  (when (pos? (count (:redo-stack hist)))
    (let [entry (peek (:redo-stack hist))
          new-hist (assoc hist
                     :redo-stack (pop (:redo-stack hist))
                     :undo-stack (conj (:undo-stack hist) entry))]
      [new-hist (:changes entry)])))

(defn can-undo? [hist] (pos? (count (:undo-stack hist))))
(defn can-redo? [hist] (pos? (count (:redo-stack hist))))

;; ── History-aware dispatch ─────────────────────────────────────────

(defn dispatch-with-history
  "Like view-dispatch but records the change in history for undo."
  [view hist specs timestamp]
  (let [old-state (v/view-state view)
        old-doc (:doc old-state)
        new-view (apply v/view-dispatch view specs)
        new-state (v/view-state new-view)
        ;; Build the changeset that was applied
        changes (let [tr (apply st/update-state old-state specs)]
                  (:changes tr))
        ;; Build inverse for undo
        inverse (cs/invert changes old-doc)
        new-hist (history-push hist changes inverse timestamp)]
    [new-view new-hist]))

(defn undo
  "Undo the last change."
  [view hist]
  (let [result (history-undo hist)]
    (if result
      (let [[new-hist inverse] result
            new-view (v/view-dispatch view
                       {:changes (cs/apply-changeset inverse (:doc (v/view-state view)))})]
        ;; Apply the inverse changeset directly
        (let [old-doc (:doc (v/view-state view))
              new-doc (cs/apply-changeset inverse old-doc)
              new-state (assoc (v/view-state view) :doc new-doc)]
          [(assoc view :state new-state) new-hist]))
      [view hist])))

(defn redo
  "Redo the last undone change."
  [view hist]
  (let [result (history-redo hist)]
    (if result
      (let [[new-hist changes] result
            old-doc (:doc (v/view-state view))
            new-doc (cs/apply-changeset changes old-doc)
            new-state (assoc (v/view-state view) :doc new-doc)]
        [(assoc view :state new-state) new-hist])
      [view hist])))

(ns veil.state
  "Immutable EditorState and Transaction.

   EditorState is the complete snapshot of the editor at a point in time.
   Transactions describe state transitions: changes + selection + effects.
   Applying a transaction produces a new EditorState.

   Phase 2 of the Veil code editor." {:vs/lang true}
  (:require [veil.text :as t]
            [veil.changeset :as cs]
            [veil.selection :as sel]))

;; ── EditorState ────────────────────────────────────────────────────

(defn create-state
  "Create an initial EditorState.
   doc: string or IText. selection: EditorSelection or nil (defaults to cursor at 0)."
  ([doc-or-str]
   (create-state doc-or-str nil))
  ([doc-or-str selection]
   ;; a document is told by its shape: the runtime carries a :-led string as a
   ;; keyword, so (string? doc-or-str) is false for text that starts with `:`
   (let [doc (if (or (t/leaf? doc-or-str) (t/node? doc-or-str))
               doc-or-str
               (t/text-from-string doc-or-str))]
     {:type      :editor-state
      :doc       doc
      :selection (or selection (sel/cursor 0))
      :config    nil
      :values    nil})))

(defn state-doc [state] (:doc state))
(defn state-selection [state] (:selection state))

;; ── Transaction ────────────────────────────────────────────────────

(defn- make-transaction
  "Create a transaction from a state and specs."
  [state changes sel effects annotations]
  {:type         :transaction
   :start-state  state
   :changes      changes
   :selection    sel
   :effects      (or effects [])
   :annotations  (or annotations {})})

(defn- parse-change-spec
  "Convert a change spec map to a ChangeSet.
   Spec: {:from N :to N :insert \"text\"} or a ChangeSet directly."
  [spec doc-length]
  (cond
    ;; Already a changeset
    (:sections spec)
    spec
    ;; Change spec with from/to/insert
    (:from spec)
    (let [from   (:from spec)
          to     (or (:to spec) from)
          insert (or (:insert spec) "")]
      (cs/simple-change doc-length from to insert))
    ;; Empty / no change
    :else
    (cs/empty-changeset doc-length)))

(defn update-state
  "Create a transaction from change specifications.
   Each spec is a map with optional :changes, :selection, :effects, :annotations.
   Multiple specs are composed."
  [state & specs]
  (let [doc-len (t/text-length (:doc state))]
    (loop [specs specs
           changes (cs/empty-changeset doc-len)
           sel-override nil
           effects []
           annotations {}]
      (if (empty? specs)
        (make-transaction state changes sel-override effects annotations)
        (let [spec (first specs)]
          (cond
            ;; Simple change spec: {:from :to :insert}
            (:from spec)
            (let [c (parse-change-spec spec (:old-length changes))]
              ;; Compose: existing changes + this change on the resulting doc
              (recur (next specs)
                     (if (= (:old-length changes) (:new-length changes))
                       c  ;; First real change replaces identity
                       (cs/compose changes c))
                     sel-override effects annotations))

            ;; Wrapped changes: {:changes {...}}
            (:changes spec)
            (let [c (parse-change-spec (:changes spec) (:old-length changes))
                  new-changes (if (= (:old-length changes) (:new-length changes))
                                c
                                (cs/compose changes c))]
              (recur (next specs)
                     new-changes
                     (or (:selection spec) sel-override)
                     (into effects (or (:effects spec) []))
                     (merge annotations (or (:annotations spec) {}))))

            ;; Selection-only spec
            (:selection spec)
            (recur (next specs) changes (:selection spec) effects annotations)

            :else
            (recur (next specs) changes sel-override effects annotations)))))))

(defn transaction-state
  "Derive the new EditorState from a transaction."
  [tr]
  (let [start    (:start-state tr)
        changes  (:changes tr)
        old-doc  (:doc start)
        is-identity (and (= (:old-length changes) (:new-length changes))
                        ;; Check sections: identity has just one section [len, -1]
                        (let [secs (:sections changes)]
                          (and (= 2 (count secs))
                               (= -1 (nth secs 1)))))
        new-doc  (if is-identity
                   old-doc  ;; No actual changes (identity changeset)
                   (cs/apply-changeset changes old-doc))
        new-sel  (if (:selection tr)
                   (:selection tr)
                   (sel/selection-map (:selection start) changes))]
    (assoc start
      :doc new-doc
      :selection new-sel)))

(defn dispatch
  "Apply specs to a state, returning the new state.
   Convenience: (dispatch state spec1 spec2 ...) = create transaction + derive."
  [state & specs]
  (let [tr (apply update-state state specs)]
    (transaction-state tr)))

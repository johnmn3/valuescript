(ns veil.app.tabs
  "Tab state management for the Veil editor.

   Each tab holds: {:file :doc :cursor :scroll :dirty :original-doc}
   Tab state: {:tabs [] :active 0}

   Phase 20 of the Veil code editor." {:vs/lang true})

;; ── Construction ──────────────────────────────────────────────────

(defn empty-tab-state
  "Create an empty tab state."
  []
  {:tabs []
   :active 0})

;; ── Query ─────────────────────────────────────────────────────────

(defn find-tab
  "Returns index of tab with matching file-path, or -1 if not found."
  [tab-state file-path]
  (let [tabs (:tabs tab-state)]
    (loop [i 0]
      (if (>= i (count tabs))
        -1
        (if (= file-path (:file (nth tabs i)))
          i
          (recur (inc i)))))))

(defn tab-count
  "Returns the number of open tabs."
  [tab-state]
  (count (:tabs tab-state)))

(defn active-tab
  "Returns the active tab map, or nil."
  [tab-state]
  (let [tabs (:tabs tab-state)
        idx (:active tab-state)]
    (when (and (>= idx 0) (< idx (count tabs)))
      (nth tabs idx))))

;; ── Mutations (pure — return new tab-state) ───────────────────────

(defn add-tab
  "Add a new tab for file-path with doc content, or switch to existing.
   Returns new tab-state."
  [tab-state file-path doc]
  (let [existing (find-tab tab-state file-path)]
    (if (>= existing 0)
      ;; Already open — just switch to it
      (assoc tab-state :active existing)
      ;; New tab
      (let [new-tab {:file file-path
                     :doc doc
                     :original-doc doc
                     :cursor 0
                     :scroll 0
                     :dirty false}
            tabs (conj (:tabs tab-state) new-tab)]
        (assoc tab-state
          :tabs tabs
          :active (dec (count tabs)))))))

(defn close-tab
  "Remove tab at index. Adjusts active index. Returns new tab-state."
  [tab-state index]
  (let [tabs (:tabs tab-state)
        active (:active tab-state)]
    (if (or (< index 0) (>= index (count tabs)))
      tab-state
      (let [new-tabs (into [] (concat (subvec tabs 0 index)
                                       (subvec tabs (inc index))))
            new-active (cond
                         ;; No tabs left
                         (= 0 (count new-tabs)) 0
                         ;; Closed tab was before active — shift left
                         (< index active) (dec active)
                         ;; Closed active tab — clamp to last
                         (>= active (count new-tabs)) (dec (count new-tabs))
                         ;; Otherwise keep same index
                         :else active)]
        (assoc tab-state
          :tabs new-tabs
          :active new-active)))))

(defn switch-tab
  "Switch to tab at index. Returns new tab-state."
  [tab-state index]
  (let [tabs (:tabs tab-state)]
    (if (or (< index 0) (>= index (count tabs)))
      tab-state
      (assoc tab-state :active index))))

(defn update-active-tab
  "Update the active tab's fields (merge updates map). Returns new tab-state."
  [tab-state updates]
  (let [tabs (:tabs tab-state)
        idx (:active tab-state)]
    (if (or (< idx 0) (>= idx (count tabs)))
      tab-state
      (let [tab (nth tabs idx)
            new-tab (merge tab updates)
            new-tabs (assoc tabs idx new-tab)]
        (assoc tab-state :tabs new-tabs)))))

(defn next-tab
  "Cycle to next tab (wraps). Returns new tab-state."
  [tab-state]
  (let [n (count (:tabs tab-state))]
    (if (<= n 1)
      tab-state
      (assoc tab-state :active (mod (inc (:active tab-state)) n)))))

(defn prev-tab
  "Cycle to previous tab (wraps). Returns new tab-state."
  [tab-state]
  (let [n (count (:tabs tab-state))]
    (if (<= n 1)
      tab-state
      (assoc tab-state :active (mod (+ (:active tab-state) (dec n)) n)))))

(defn close-all-tabs
  "Close all tabs. Returns empty tab-state."
  [tab-state]
  (empty-tab-state))

(defn close-other-tabs
  "Close all tabs except the one at index. Returns new tab-state."
  [tab-state index]
  (let [tabs (:tabs tab-state)]
    (if (or (< index 0) (>= index (count tabs)))
      tab-state
      {:tabs [(nth tabs index)]
       :active 0})))

(defn close-tabs-to-right
  "Close all tabs to the right of index. Returns new tab-state."
  [tab-state index]
  (let [tabs (:tabs tab-state)
        active (:active tab-state)]
    (if (or (< index 0) (>= index (count tabs)))
      tab-state
      (let [new-tabs (subvec tabs 0 (inc index))
            new-active (min active index)]
        (assoc tab-state
          :tabs new-tabs
          :active new-active)))))

(defn close-saved-tabs
  "Close all tabs that are not dirty. Returns new tab-state."
  [tab-state]
  (let [tabs (:tabs tab-state)
        active (:active tab-state)
        active-file (when (and (>= active 0) (< active (count tabs)))
                      (:file (nth tabs active)))
        dirty-tabs (filterv (fn [t] (:dirty t)) tabs)
        ;; Find the active file in the remaining tabs
        new-active-idx (loop [i 0]
                         (if (>= i (count dirty-tabs))
                           (max 0 (dec (count dirty-tabs)))
                           (if (= active-file (:file (nth dirty-tabs i)))
                             i
                             (recur (inc i)))))]
    {:tabs dirty-tabs
     :active new-active-idx}))

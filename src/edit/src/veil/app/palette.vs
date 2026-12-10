(ns veil.app.palette
  "Command palette and quick-open logic for the Veil code editor.

   Provides fuzzy matching, command filtering, and palette state management.
   Used by the command palette (Ctrl+Shift+P), quick file open (Ctrl+P),
   and go-to-line (Ctrl+G) overlays.

   Phase 25 of the Veil code editor." {:vs/lang true})

;; ── Command construction ─────────────────────────────────────────

(defn make-command
  "Create a command entry for the palette.
   id: unique string identifier (e.g. \"toggle-sidebar\")
   cmd-name: display name (e.g. \"Toggle Sidebar\")
   keybinding: shortcut display string or nil (e.g. \"Ctrl+B\")
   category: grouping category (e.g. \"View\")
   run-fn: function to execute when selected"
  [id cmd-name keybinding category run-fn]
  {:id id
   :name cmd-name
   :keybinding keybinding
   :category category
   :run run-fn})

;; ── Fuzzy matching ───────────────────────────────────────────────

(defn fuzzy-match?
  "Case-insensitive substring match. Returns true if query is a
   substring of text (case-insensitive)."
  [query text]
  (if (or (nil? query) (= "" query))
    true
    (let [lq (.toLowerCase query)
          lt (.toLowerCase text)]
      (some? (__vs-rt-str-find lt lq 0)))))

(defn fuzzy-score
  "Score a match for sorting. Lower is better.
   Exact prefix match = 0, contains early = position, no match = 9999."
  [query text]
  (if (or (nil? query) (= "" query))
    0
    (let [lq (.toLowerCase query)
          lt (.toLowerCase text)
          idx (__vs-rt-str-find lt lq 0)]
      (if (nil? idx)
        9999
        idx))))

;; ── Command filtering ────────────────────────────────────────────

(defn filter-commands
  "Filter commands matching query, sorted by relevance (best match first)."
  [commands query]
  (if (or (nil? query) (= "" query))
    commands
    (let [matches (filter (fn [cmd] (fuzzy-match? query (:name cmd))) commands)
          scored  (map (fn [cmd] {:cmd cmd :score (fuzzy-score query (:name cmd))}) matches)
          sorted  (sort-by (fn [entry] (:score entry)) scored)]
      (map (fn [entry] (:cmd entry)) sorted))))

;; ── Palette state ────────────────────────────────────────────────

(defn make-palette-state
  "Create initial palette state."
  []
  {:open false
   :mode :commands    ;; :commands, :files, or :goto
   :query ""
   :selected 0
   :items []})

(defn open-palette
  "Open the palette in the given mode. Resets query and selection."
  [state mode]
  (assoc state
    :open true
    :mode mode
    :query ""
    :selected 0))

(defn close-palette
  "Close the palette."
  [state]
  (assoc state :open false))

(defn update-query
  "Update the search query and re-filter items. Resets selection to 0."
  [state query commands]
  (let [filtered (filter-commands commands query)]
    (assoc state
      :query query
      :items (vec filtered)
      :selected 0)))

(defn select-next
  "Move selection down by one, wrapping at the end."
  [state]
  (let [n (count (:items state))]
    (if (<= n 0)
      state
      (assoc state :selected (mod (inc (:selected state)) n)))))

(defn select-prev
  "Move selection up by one, wrapping at the beginning."
  [state]
  (let [n (count (:items state))]
    (if (<= n 0)
      state
      (assoc state :selected (mod (+ (:selected state) (dec n)) n)))))

(defn selected-item
  "Returns the currently selected item, or nil."
  [state]
  (let [items (:items state)
        idx (:selected state)]
    (when (and (>= idx 0) (< idx (count items)))
      (nth items idx))))

(ns veil.autocomplete
  "Autocomplete — completion engine + popup.

   CompletionSource: (fn [context] completions-or-nil)
   CompletionContext: {:state EditorState :pos int :explicit bool}
   Completion: {:label str :detail str :apply fn-or-str :type keyword}

   Phase 11 of the Veil code editor." {:vs/lang true}
  (:require [veil.text :as t]
            [veil.selection :as sel]))

;; ── Completion types ───────────────────────────────────────────────

(defn make-completion [label detail apply-val comp-type]
  {:type :completion
   :label label
   :detail (or detail "")
   :apply apply-val  ;; string to insert, or (fn [view from to] new-view)
   :comp-type (or comp-type :text)})  ;; :function :keyword :variable :method :text

(defn make-completion-context [state pos explicit]
  {:state state :pos pos :explicit explicit})

(defn make-completion-result [from completions]
  {:type :completion-result
   :from from
   :completions completions})

;; ── Word-at-cursor ─────────────────────────────────────────────────

(defn word-before-cursor
  "Extract the word fragment before the cursor position.
   Returns {:from pos :text str} or nil."
  [doc pos]
  (if (<= pos 0)
    nil
    (let [line (t/text-line-at doc pos)
          line-text (:text line)
          col (- pos (:from line))
          ;; Walk backwards from cursor to find word start
          word-start (loop [i (dec col)]
                       (if (< i 0)
                         0
                         (let [ch (.slice line-text i (inc i))]   ;; a one-byte string (a String's .charAt is a char, UP1 A1)
                           (if (or (= ch " ") (= ch "\t") (= ch "(")
                                   (= ch ")") (= ch "[") (= ch "]")
                                   (= ch "{") (= ch "}") (= ch "\n"))
                             (inc i)
                             (recur (dec i))))))]
      (if (= word-start col)
        nil
        {:from (+ (:from line) word-start)
         :text (.slice line-text word-start col)}))))

;; ── Filtering ──────────────────────────────────────────────────────

(defn- fuzzy-match?
  "Simple prefix match (case-insensitive)."
  [query label]
  (let [q (.toLowerCase query)
        l (.toLowerCase label)]
    (.startsWith l q)))

(defn filter-completions
  "Filter completions by the current word prefix."
  [completions prefix]
  (if (or (nil? prefix) (= "" prefix))
    completions
    (loop [i 0 result []]
      (if (>= i (count completions))
        result
        (let [c (nth completions i)]
          (recur (inc i)
                 (if (fuzzy-match? prefix (:label c))
                   (conj result c)
                   result)))))))

;; ── Autocomplete state ─────────────────────────────────────────────

(defn make-autocomplete-state []
  {:type :autocomplete-state
   :active false
   :from 0
   :completions []
   :filtered []
   :selected 0
   :prefix ""})

(defn activate
  "Start autocomplete at the given position with completions."
  [ac-state from completions prefix]
  (let [filtered (filter-completions completions prefix)]
    (assoc ac-state
      :active true
      :from from
      :completions completions
      :filtered filtered
      :selected 0
      :prefix prefix)))

(defn update-prefix
  "Update the filter prefix (as user types)."
  [ac-state new-prefix]
  (let [filtered (filter-completions (:completions ac-state) new-prefix)]
    (assoc ac-state
      :filtered filtered
      :selected 0
      :prefix new-prefix)))

(defn select-next [ac-state]
  (let [n (count (:filtered ac-state))]
    (if (zero? n) ac-state
      (assoc ac-state :selected (mod (inc (:selected ac-state)) n)))))

(defn select-prev [ac-state]
  (let [n (count (:filtered ac-state))]
    (if (zero? n) ac-state
      (assoc ac-state :selected (mod (+ (dec (:selected ac-state)) n) n)))))

(defn accept
  "Accept the currently selected completion.
   Returns {:spec change-spec :ac-state new-state} or nil."
  [ac-state]
  (let [filtered (:filtered ac-state)
        idx (:selected ac-state)]
    (when (and (:active ac-state) (pos? (count filtered)) (< idx (count filtered)))
      (let [completion (nth filtered idx)
            apply-val (:apply completion)]
        {:spec {:from (:from ac-state)
                :to (+ (:from ac-state) (.-length (or (:prefix ac-state) "")))
                :insert (if (string? apply-val) apply-val (:label completion))}
         :ac-state (assoc ac-state :active false)}))))

(defn dismiss [ac-state]
  (assoc ac-state :active false))

;; ── Popup hiccup ───────────────────────────────────────────────────

(defn autocomplete-hiccup
  "Render the autocomplete popup as hiccup."
  [ac-state]
  (when (:active ac-state)
    (let [filtered (:filtered ac-state)
          selected (:selected ac-state)]
      [:div {:class "veil-autocomplete"}
        (loop [i 0 items []]
          (if (>= i (min 10 (count filtered)))  ;; max 10 visible
            (into [:ul] items)
            (let [c (nth filtered i)
                  cls (if (= i selected) "veil-ac-selected" "veil-ac-item")]
              (recur (inc i)
                     (conj items
                       [:li {:class cls}
                         [:span {:class "veil-ac-label"} (:label c)]
                         [:span {:class "veil-ac-detail"} (:detail c)]])))))])))

(ns veil.keymap
  "Key parsing + binding dispatch.

   Keymaps are vectors of {:key \"Mod-z\" :run command-fn} entries.
   Key strings are parsed into {:mod bool :shift bool :alt bool
   :meta bool :key \"z\"} and matched against keyboard events.

   Phase 9 of the Veil code editor." {:vs/lang true}
  (:require [clojure.string :as str]))

;; ── Key string parsing ─────────────────────────────────────────────

(defn- parse-key-str
  "Parse a key string like 'Mod-Shift-z' into components."
  [s]
  (let [parts (str/split s #"-" -1)
        n (count parts)]
    (loop [i 0 mods {:mod false :shift false :alt false :meta false}]
      (if (>= i (dec n))
        ;; Last part is the key
        (assoc mods :key (if (< i n) (nth parts i) ""))
        (let [part (nth parts i)]
          (recur (inc i)
                 (case part
                   "Mod"   (assoc mods :mod true)
                   "Ctrl"  (assoc mods :mod true)
                   "Shift" (assoc mods :shift true)
                   "Alt"   (assoc mods :alt true)
                   "Meta"  (assoc mods :meta true)
                   mods)))))))

(defn- event-matches?
  "Check if a keyboard event matches a parsed key binding."
  [parsed event]
  (and (= (.toLowerCase (or (:key parsed) ""))
          (.toLowerCase (or (:key event) "")))
       (= (:mod parsed) (or (:ctrl event) (:meta event) false))
       (= (:shift parsed) (or (:shift event) false))
       (= (:alt parsed) (or (:alt event) false))))

;; ── Keymap ─────────────────────────────────────────────────────────

(defn keymap
  "Create a keymap from a vector of {:key str :run fn} entries.
   Returns a keymap value (vector of parsed bindings)."
  [bindings]
  (loop [i 0 result []]
    (if (>= i (count bindings))
      {:type :keymap :bindings result}
      (let [b (nth bindings i)
            parsed (parse-key-str (:key b))]
        (recur (inc i) (conj result (assoc parsed :run (:run b)
                                                   :prevent (:prevent b))))))))

(defn- find-binding
  "Search a single keymap for a matching binding. Returns binding or nil."
  [km event]
  (let [bindings (:bindings km)]
    (loop [bi 0]
      (if (>= bi (count bindings))
        nil
        (let [binding (nth bindings bi)]
          (if (event-matches? binding event)
            binding
            (recur (inc bi))))))))

(defn dispatch-key
  "Dispatch a key event through keymaps. Returns [handled? new-view].
   event: {:key \"z\" :ctrl bool :shift bool :alt bool :meta bool}
   keymaps: vector of keymap values (checked in order, first match wins)."
  [view event keymaps]
  (loop [ki 0]
    (if (>= ki (count keymaps))
      [false view]
      (let [binding (find-binding (nth keymaps ki) event)]
        (if binding
          [true ((:run binding) view)]
          (recur (inc ki)))))))

;; ── Default keymap ─────────────────────────────────────────────────
;; Provides standard editing keybindings. Commands are imported
;; at the call site to avoid circular deps.

(defn default-keymap
  "Create the default keymap. Takes command functions as a map."
  [cmds]
  (keymap
    (concat
      ;; Cursor movement
      [{:key "ArrowLeft"  :run (:cursor-left cmds)}
       {:key "ArrowRight" :run (:cursor-right cmds)}
       {:key "ArrowUp"    :run (:cursor-up cmds)}
       {:key "ArrowDown"  :run (:cursor-down cmds)}
       {:key "Home"       :run (:line-start cmds)}
       {:key "End"        :run (:line-end cmds)}
       {:key "Mod-Home"   :run (:doc-start cmds)}
       {:key "Mod-End"    :run (:doc-end cmds)}]
      ;; Editing
      [{:key "Backspace"  :run (:backspace cmds)}
       {:key "Delete"     :run (:delete cmds)}
       {:key "Enter"      :run (:newline cmds)}]
      ;; Undo/redo (placeholder — actual undo needs history state)
      (when (:undo cmds)
        [{:key "Mod-z"    :run (:undo cmds)}])
      (when (:redo cmds)
        [{:key "Mod-Shift-z" :run (:redo cmds)}
         {:key "Mod-y"       :run (:redo cmds)}]))))

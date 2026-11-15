(ns test.weird)

;; Regex, chars, tagged literals
(def pattern #"[a-z]+\d{2,}")
(def newline-char \newline)
(def space-char \space)

;; Deeply nested threading
(defn pipeline [data]
  (-> data
    (assoc :step-1 true)
    (->> (map (fn [item]
               (-> item
                 (update :val inc)
                 (assoc :touched true)))))
    first
    :val))

;; Destructuring madness
(defn destructure-all
  [{:keys [a b]
    :as whole
    {:keys [x y]} :nested
    [first-item & rest-items] :items}]
  {:a a :b b :x x :y y
   :first first-item
   :rest rest-items
   :whole-keys (keys whole)})

;; Metadata variations
(def ^:dynamic *binding-var* nil)
(def ^{:doc "documented" :private true} hidden-thing 42)

;; Anonymous functions
(def inc-all (partial map inc))
(def doubled #(* % 2))
(def add-pair #(+ %1 %2))

;; Multiline string
(def long-string
  "This is a very long string that spans
multiple lines and contains \"escaped quotes\"
and various special characters: \n \t \\")

;; Set operations
(def my-set #{:alpha :beta :gamma :delta :epsilon})
(def empty-things [[] {} #{} () "" nil])

;; Interop
(defn format-date [d]
  (.toISOString d))

(defn create-error [msg]
  (js/Error. msg))

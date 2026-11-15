(ns test.app
  (:require [clojure.string :as str]))

;; === Configuration ===

(def config
  {:host "localhost"
   :port 8080
   :debug true
   :tags #{:web :api}})

;; === User management ===

(defn create-user
  "Create a new user from a name and email."
  [name email]
  {:name name
   :email email
   :id (str (random-uuid))
   :created-at (js/Date.now)})

(defn validate-user
  "Validate user data. Returns nil or error string."
  [{:keys [name email]}]
  (cond
    (empty? name) "Name is required"
    (not (str/includes? email "@")) "Invalid email"
    :else nil))

;; === Processing pipeline ===

(defn process-users
  "Process a batch of users through the pipeline."
  [users]
  (->> users
    (map #(assoc % :processed true))
    (filter :active)
    (sort-by :name)
    (into [])))

(defn summarize
  "Produce a summary map from processed users."
  [users]
  (let [total (count users)
        active (count (filter :active users))
        names (map :name users)]
    {:total total
     :active active
     :names names
     :ratio (if (pos? total) (/ active total) 0)}))

;; === Weird edge cases ===

(def ^:private secret-key "sk_live_abc123")

(defn multi-arity
  "Function with multiple arities."
  ([] (multi-arity "default"))
  ([x] (multi-arity x nil))
  ([x y]
   (println "x:" x "y:" y)
   [x y]))

(defn with-conditions
  "Function with :pre/:post."
  [x y]
  {:pre [(number? x) (number? y)]
   :post [(number? %)]}
  (+ x y))

;; Comments everywhere
(def data ; inline comment
  [1 2 ;; mid-vector comment
   3 4])

#_(def removed-form
    "This was removed with #_"
    42)

(defn deeply-nested [m]
  (let [a (:a m)
        b (get-in m [:b :c :d])]
    (when a
      (if (map? b)
        (-> b
          (assoc :found true)
          (update :count inc))
        {:error "not a map"
         :value b}))))

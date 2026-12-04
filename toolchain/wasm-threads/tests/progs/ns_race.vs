(ns ns-race
  "L05 C13 (T15, round 2 M3): making, interning into and removing namespaces from four workers at once loses nothing.
   Each worker makes 250 namespaces of its own (create-ns), interns `v` in each, and removes the odd ones (remove-ns);
   and every worker makes the SAME 100 shared namespaces and interns its own var in each. Clojure's namespace map is a
   ConcurrentHashMap and Namespace.intern a CAS: nothing a thread makes is lost. Expected: `made= 500 removed= 500
   vars= 500 shared= 400`."
  (:require [vs.thread :refer [thread-future thread-join]]))
(defn own-name [w k] (symbol (str "ns-race-own-" w "-" k)))
(defn shared-name [k] (symbol (str "ns-race-shared-" k)))
(let [fs (mapv (fn [w]
                 (thread-future
                   (fn []
                     (dotimes [k 250]
                       (let [n (own-name w k)]
                         (create-ns n)
                         (intern n 'v k)
                         (when (odd? k) (remove-ns n))))
                     (dotimes [k 100]
                       (intern (create-ns (shared-name k)) (symbol (str "v" w)) w))
                     w)))
               (range 4))]
  (run! thread-join fs)
  (let [names (set (map (fn [n] (str (ns-name n))) (all-ns)))
        evens (for [w (range 4) k (range 250) :when (even? k)] [w k])
        odds (for [w (range 4) k (range 250) :when (odd? k)] [w k])]
    (println "made=" (count (filter (fn [[w k]] (contains? names (str (own-name w k)))) evens))
             "removed=" (count (remove (fn [[w k]] (contains? names (str (own-name w k)))) odds))
             "vars=" (count (filter (fn [[w k]] (let [v (ns-resolve (own-name w k) 'v)] (and v (= k @v)))) evens))
             "shared=" (count (for [k (range 100) w (range 4)
                                    :let [v (ns-resolve (shared-name k) (symbol (str "v" w)))]
                                    :when (and v (= w @v))]
                                1)))))

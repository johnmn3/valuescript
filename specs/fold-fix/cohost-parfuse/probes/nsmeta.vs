;; CP3's probe: a namespace is a reference (Clojure's Namespace extends AReference): alter-meta! / reset-meta! on it
;; answer the new map and (meta ns) reads it; a non-reference raises a catchable exception (Clojure: ClassCastException)
(ns nsmeta)
(println "ALTER" (alter-meta! (the-ns 'nsmeta) assoc :k 1))
(println "READ" (:k (meta (the-ns 'nsmeta))))
(println "RESET" (reset-meta! (the-ns 'nsmeta) {:doc "d"}) (:doc (meta (the-ns 'nsmeta))))
(println "CAUGHT" (try (reset-meta! 1 {}) :no-throw (catch Throwable e (str "caught " (.getName (class e))))))

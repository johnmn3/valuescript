;; D9 (EVE-IN-LANDING-PLAN §4): *ns* is the namespace the LOAD is in — at compile time the namespace being compiled —
;; not the namespace of the form that reads it. eve.deftype.registry/qualified-type-key reads (ns-name *ns*) for every
;; eve type's key; eve.types/existing-def resolves the type's -type-id def through it.
;; JVM Clojure 1.12.0: D9 [d9.c d9.c 7] [d9.c d9.c 7]
(ns d9.a)
(defn cur [] (str *ns*))
(defn found [s] (when-let [v (resolve s)] @v))
(ns d9.c)
(def seven 7)
(defmacro q [] [(str *ns*) (d9.a/cur) (d9.a/found 'seven)])
(println "D9" (q) [(str *ns*) (d9.a/cur) (d9.a/found 'seven)])

;; Class/forName of a Java array class (race-nk flat U5). JVM Clojure 1.12.0 (clojure -M, 2026-11-17) and VS after the fix:
;; AC true false true true false java.lang.String [I :cnfe :cnfe   (before, VS: RUN-TRIP … ClassNotFoundException "[B")
(ns arrcls)
(println "AC" (instance? (Class/forName "[B") (byte-array 2)) (instance? (Class/forName "[B") [1])
         (instance? (Class/forName "[J") (long-array 1)) (.isArray (Class/forName "[J")) (.isArray String)
         (.getName (.getComponentType (Class/forName "[Ljava.lang.String;")))
         (.getName (.getComponentType (Class/forName "[[I")))
         (try (Class/forName "[X") (catch ClassNotFoundException e :cnfe))
         (try (Class/forName "[Lno.Such;") (catch ClassNotFoundException e :cnfe)))

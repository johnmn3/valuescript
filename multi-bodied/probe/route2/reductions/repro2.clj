;; Each top-level form is evaluated under its own DynamicClassLoader (Compiler.eval);
;; a class defined in one form is found from a later form only through
;; clojure.lang.DynamicClassLoader.classCache: ConcurrentHashMap<String, SoftReference<Class>>.
(gen-interface :name repro.G1 :methods [[foo [] Object]])
(println "no gc  :" (try (Class/forName "repro.G1" false (clojure.lang.RT/baseLoader)) (catch Throwable t (str "FAIL " t))))
(gen-interface :name repro.G2 :methods [[foo [] Object]])
(System/gc)
(println "after gc:" (try (Class/forName "repro.G2" false (clojure.lang.RT/baseLoader)) (catch Throwable t (str "FAIL " t))))
(println "REPRO2 DONE")

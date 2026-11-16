(ns jvmprobe.resolve
  "requiring-resolve on a static artifact: eve.flat's verbs and eve.atom's flat delivery find their lane this way.
   A measurement probe."
  (:require [clojure.string :as str]))
(println "RESOLVE linked ns ->" (pr-str (requiring-resolve 'clojure.string/upper-case)))
(println "RESOLVE linked ns, called ->" (try (pr-str (@(requiring-resolve 'clojure.string/upper-case) "ok")) (catch Throwable e (str "THREW " (.getMessage e)))))
(println "RESOLVE unlinked ns ->" (try (pr-str (requiring-resolve 'eve.flat.chunk/pack)) (catch Throwable e (str "THREW " (.getMessage e)))))

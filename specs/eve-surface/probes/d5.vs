;; D5 (EVE-IN-LANDING-PLAN §4, the boundary after E1): a `defonce` var read by a macro at expansion time, as eve's type
;; macros read their registries (eve.deftype-proto.macros.registry, eve.deftype.registry: (defonce registry (atom {}))).
;; On THE SESSION's route (the file defines macros) the var holds a fn at macro time: `E … #object[fn]` (pair
;; 0bf7afd15f8981c7 and 957a9f002edca167). The same expansion written as a `def` reads its atom.
;; JVM Clojure 1.12.0 (s's init written `(atom {})`, prog-h-defonce being VS's): D5 {:k 1} {:k 1}
(ns d5.main)
(defonce r (atom {}))
(def s (vs.core/prog-h-defonce (var s) (fn [] (atom {}))))
(defmacro m [] (swap! r assoc :k 1) (pr-str @r))
(defmacro n [] (swap! s assoc :k 1) (pr-str @s))
(println "D5" (m) (n))

(ns in-targets
  "L05 C9 (T10): `(in target body)` and `(spawn {:id ...})` on the mesh (L13 C13/C14). `@(in :pool (+ 1 2))` is 3 on a
   worker; a named worker handle routes two `in` calls to the SAME worker (worker ids are >= 1, main is 0). Expected:
   `pool= 3` and `same= true ids= N N`."
  (:require [vs.thread :refer [worker-id]]))
(println "pool=" @(in :pool (+ 1 2)))
(when (zero? (worker-id))
  (let [h (spawn {:id :w1})
        a @(in h (worker-id))
        b @(in h (worker-id))]
    (println "same=" (and (= a b) (pos? a)) "ids=" a b)))

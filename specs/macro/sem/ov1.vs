(ns sem.ov1)
;; a deftype method overloaded by parameter TYPE at one arity (java.util.List's remove(int) / remove(Object), which
;; eve.flat.chunk's defseqhandle implements): the hinted overload takes a primitive, the other an Object
(definterface IR (rm [^int i]) (rm [o]))
(deftype R [v] IR (rm [this ^int i] [:int (+ v i)]) (rm [this ^Object o] [:obj o]))
(defmacro twice [x] `[~x ~x])
(let [r (R. 1)]
  (println "SEM" (.rm r (int 3)) (.rm r (quote x)) (twice (.rm r :k))))

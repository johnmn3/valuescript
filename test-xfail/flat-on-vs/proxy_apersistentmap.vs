(ns j1.main)
(def m (proxy [clojure.lang.APersistentMap] []
         (valAt ([k] (if (= k :a) 1 nil)) ([k nf] (if (= k :a) 1 nf)))
         (count [] 1)
         (seq [] (list (clojure.lang.MapEntry. :a 1)))
         (containsKey [k] (= k :a))
         (entryAt [k] (when (= k :a) (clojure.lang.MapEntry. :a 1)))
         (iterator [] (clojure.lang.SeqIterator. (list (clojure.lang.MapEntry. :a 1))))))
(println "j1" (get m :a) (count m) (map? m) (= m {:a 1}))

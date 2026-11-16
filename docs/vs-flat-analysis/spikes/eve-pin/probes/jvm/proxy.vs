(ns jvmprobe.proxy
  "eve.flat.chunk's map handle is a proxy of clojure.lang.APersistentMap (defmapproxy). A measurement probe.")
(def m (proxy [clojure.lang.APersistentMap] []
         (valAt ([k] (when (= k :a) 1)) ([k nf] (if (= k :a) 1 nf)))
         (count [] 1)
         (containsKey [k] (= k :a))
         (seq [] (seq [(clojure.lang.MapEntry. :a 1)]))))
(println "PROXY (get m :a) ->" (try (pr-str (get m :a)) (catch Throwable e (str "THREW " (.getMessage e)))))
(println "PROXY (count m) ->" (try (pr-str (count m)) (catch Throwable e (str "THREW " (.getMessage e)))))
(println "PROXY (= m {:a 1}) ->" (try (pr-str (= m {:a 1})) (catch Throwable e (str "THREW " (.getMessage e)))))

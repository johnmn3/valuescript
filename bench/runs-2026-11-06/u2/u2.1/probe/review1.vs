(ns review1 (:require [vs.memstat :as m]))
(defn ms [] (vs.core/rt-now-us))
(let [t0 (System/currentTimeMillis)
      v (reduce (fn [acc i] (into acc (map inc) [i])) [] (range 3000))
      t1 (System/currentTimeMillis)]
  (println "INTO-ACC-3000" (count v) "ms" (- t1 t0)))
(let [t0 (System/currentTimeMillis)
      v (reduce (fn [acc i] (into acc (map inc) [i])) [] (range 6000))
      t1 (System/currentTimeMillis)]
  (println "INTO-ACC-6000" (count v) "ms" (- t1 t0)))
(println "INTO-META" (meta (into (with-meta [1] {:m 1}) (map inc) [2])) (into [1] (halt-when odd?) [2 3]))
(println "PRINT-REDUCED" (print-str (reduced "a")) "|" (pr-str (reduced "a")))
(println "CAT-EXINFO" (try (into [] cat [(ex-info "m" {:a 1})]) (catch :default e (str "threw " (.getMessage e)))))
(println "CAT-ARRAY" (try (transduce cat conj [] [(array 1 2)]) (catch :default e (str "threw " (.getMessage e)))))

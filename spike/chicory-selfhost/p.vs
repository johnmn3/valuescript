(ns spike.chicory)

(defn add3 [a b c] (+ a b c))

(defn kerr [n] (try (if (> n 2) (throw (ex-info "big" {:n n})) n) (catch :default e (:n (ex-data e)))))

(println "add3" (add3 1 2 39))
(println "kerr" (kerr 7))

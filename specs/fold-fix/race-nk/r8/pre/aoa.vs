(ns aoa)
(println "A1" (try (assoc {} :a 1 :b) :no-throw (catch Exception e [:threw (ex-message e)])))
(println "A2" (try (assoc {} :a 1 :b 2 :c 3 :d) :no-throw (catch Exception e [:threw (ex-message e)])))
(let [seen (atom [])]
  (println "A3" (try (assoc {} :a 1 (do (swap! seen conj :ran) :b)) :no-throw (catch Exception e :threw)) @seen))
(println "B1" (= {:a 1} (assoc {} :a 1)) (= {:a 1 :b 2} (assoc {} :a 1 :b 2)) (= {:a 1 :b 2 :c 3} (assoc {} :a 1 :b 2 :c 3)))
(println "B2" (persistent! (assoc! (transient {}) :a 1 :b)) (= {:a 1 :b nil} (persistent! (assoc! (transient {}) :a 1 :b))))

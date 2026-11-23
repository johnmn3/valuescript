(println "clojure-version" (clojure-version))
(defn cf-nested [v] (reduce + 0 (map inc (filter even? v))))
(defn cf-transduce [v] (transduce (comp (map inc) (filter even?)) + 0 v))
(defn gate-printing-run [s]
      (with-out-str (run! (fn [x] (print "p" x " ")) (map (fn [x] (print "g" x " ") x) s))))
(defn gate-printing-into [s]
      (with-out-str (into [] (map (fn [x] (print "g" x " ") x)) s)))
(defn gate-printing-doseq [s]
      (with-out-str (doseq [x (map (fn [y] (print "g" y " ") y) s)] (print "p" x " "))))
(println "1 (cf-nested [1 2 3 4]) =>" (pr-str (cf-nested [1 2 3 4])))
(println "2 (cf-transduce [1 2 3 4]) =>" (pr-str (cf-transduce [1 2 3 4])))
(println "3 (reduce conj (partition-all 2 [1 2 3])) =>" (pr-str (reduce conj (partition-all 2 [1 2 3]))) "· = [[1 2] [3]]?" (= [[1 2] [3]] (reduce conj (partition-all 2 [1 2 3]))))
(println "4 (transduce (comp (map inc) (partition-all 2)) conj [] [1 2 3]) =>" (pr-str (transduce (comp (map inc) (partition-all 2)) conj [] [1 2 3])))
(println "5 (gate-printing-run [1 2 3]) =>" (pr-str (gate-printing-run [1 2 3])))
(println "6 (gate-printing-into [1 2 3]) =>" (pr-str (gate-printing-into [1 2 3])))
(println "7 (gate-printing-doseq [1 2 3]) =>" (pr-str (gate-printing-doseq [1 2 3])))

;; P3 item (b): (/ 1.0 0) in three forms — literal operands, let-bound locals, and operands boxed behind a vector read —
;; because the JVM's primitive and Object overloads of divide can answer differently.
;; VS   VS_ENGINE=wasmtime VS_MAX_THREADS=1 bin/vs run bench/perfc/p3_div.clj        JVM  clojure -M bench/perfc/p3_div.clj
(ns perfc.p3-div)
(def o [1.0 0 0.0 1])
(defn g [i] (nth o i))
(defn row [nm f]
  (println nm (try (let [r (f)] (pr-str [(str (type r)) r])) (catch Throwable e (str "THROWS " (str (type e)))))))
(row "literal (/ 1.0 0)" (fn [] (/ 1.0 0)))
(row "locals (let [a 1.0 b 0] (/ a b))" (fn [] (let [a 1.0 b 0] (/ a b))))
(row "boxed (/ (g 0) (g 1))" (fn [] (/ (g 0) (g 1))))
(row "literal (/ 1.0 0.0)" (fn [] (/ 1.0 0.0)))
(row "boxed (/ (g 0) (g 2))" (fn [] (/ (g 0) (g 2))))
(row "literal (/ 1 0.0)" (fn [] (/ 1 0.0)))
(row "boxed (/ (g 3) (g 2))" (fn [] (/ (g 3) (g 2))))

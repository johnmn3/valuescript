;; `(def x)` in eval gives x no root, as in Clojure (JVM Clojure 1.12.0 answers each line below). MEASURED before
;; (2026-12-30): `(.hasRoot (def x))` was true, so the expansion of Clojure's own defonce never defined its name.
(ns ^{:vs/repl true} hi-repl-unbound-def-test
  (:require [clojure.test :refer [deftest is]]))

(deftest a-def-with-no-value-has-no-root
  (is (= false (eval '(.hasRoot (def ub-a)))))
  (is (= true (eval '(.hasRoot (def ub-b 1)))))
  (is (= false (eval '(bound? (def ub-c))))))

(deftest a-def-with-no-value-keeps-the-root-it-has
  (is (= [true 5] (eval '(do (def ub-d 5) [(.hasRoot (def ub-d)) ub-d])))))

(deftest clojure-s-defonce-defines-its-name
  (is (= 6 (eval '(do (let [v (def ub-e)] (when-not (.hasRoot v) (def ub-e 6))) ub-e))))
  (is (= 7 (eval '(do (def ub-f 7) (let [v (def ub-f)] (when-not (.hasRoot v) (def ub-f 8))) ub-f)))))

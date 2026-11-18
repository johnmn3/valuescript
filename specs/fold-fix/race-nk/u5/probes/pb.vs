;; U3 (b)'s repro (U3.md 10:44 AM ET), as a program: a user macro whose expansion writes a macro, then a defn using it.
;; Clojure 1.12.0 (clojure -M, measured 2026-11-17): PB 2
(ns pb (:refer-clojure :exclude [inc]))
(defmacro defm [] '(do (defmacro inc [x] (list 'clojure.core/+ x 1))))
(defm)
(defn g [y] (inc y))
(println "PB" (g 1))

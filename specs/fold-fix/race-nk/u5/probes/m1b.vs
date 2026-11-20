;; (b') widened: a variadic macro at argc 0..3, a fixed + rest macro, a two-arity macro with a rest arity.
;; Clojure 1.12.0 (clojure -M, measured 2026-11-17): M1B nil (1) (1 2) (1 2 3) [a (b c)] [a nil] :one (x y z)
(ns m1b)
(defmacro va [& args] (list 'quote args))
(defmacro fr [a & more] (list 'quote [a more]))
(defmacro two ([x] :one) ([x & more] (list 'quote (cons x more))))
(println "M1B" (va) (va 1) (va 1 2) (va 1 2 3) (fr a b c) (fr a) (two 7) (two x y z))

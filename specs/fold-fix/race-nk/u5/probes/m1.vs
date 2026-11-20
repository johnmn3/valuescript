;; U3 (b')'s repro (U3.md 11:07 AM ET, q22): a session-loaded variadic macro called at argc 1 and 2.
;; Clojure 1.12.0 (clojure -M, measured 2026-11-17): M1 (5) (5 6)
(ns m1)
(defmacro m1 [& args] (list 'quote args))
(println "M1" (m1 5) (m1 5 6))

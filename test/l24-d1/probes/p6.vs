;; RECONSTRUCTION (U1.1 Part A, 2026-10-29): l24-d1-STATUS.md gives this probe only by name/outcome, not its text; this body is written to its description.
;; l24-d1: p6 defmacro with a loop → [a b c].
;; expect: [a b c]
(ns p6)
(defmacro abc []
  (let [v (loop [i 0 v []] (if (< i 3) (recur (+ i 1) (conj v (symbol (str (nth "abc" i))))) v))]
    `(quote ~v)))
(println (abc))

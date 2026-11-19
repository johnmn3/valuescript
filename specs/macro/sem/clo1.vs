;; A closure called while a macro expands, whatever it captures (EVE-IN-LANDING-PLAN D6): the fn a macro's helpers hand
;; to reduce / mapv / map / sort-by, with two or more captures. MEASURED before: THE SESSION's image trapped
;; (`wasm trap: unreachable`) at the first call of one whose captures + params pass 3.
(ns sem.clo1)
(defn sum2 [a b xs] (reduce (fn [acc x] (+ acc x a b)) 0 xs))
(defn sum3 [a b c xs] (reduce (fn [acc x] (+ acc x a b c)) 0 xs))
(defn keyed [a b c d] (mapv (fn [k] (get {a :a b :b c :x d :y} k)) [a b]))
(defn five [a b c d e] ((fn [] (+ a b c d e))))
(defn by [a b c] (sort-by (fn [x] (* x a b c)) [3 1 2]))
(defn three [a b c d] ((fn [x y z] [a b c d x y z]) 5 6 7))
(defmacro m1 [] (sum2 10 100 [1 2 3]))
(defmacro m2 [] (sum3 1 10 100 [500 500]))
(defmacro m3 [] (keyed 1 2 3 4))
(defmacro m4 [] (five 1 2 3 4 5))
(defmacro m5 [] (list 'quote (by 1 -1 1)))
(defmacro m6 [] (three 1 2 3 4))
(println "SEM" (m1) (m2) (m3))
(println "SEM" (m4) (m5) (m6))

(ns num.both
  "A language namespace in the number mode: its multi-arity function is copied into the program that requires it."
  {:vs/lang true :vs/user-values true})

(def half-of 2)

(defn measure
  ([] (/ 1 half-of))
  ([a b] [(/ a b) (count "héllo")]))

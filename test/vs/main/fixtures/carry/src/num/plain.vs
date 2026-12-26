(ns num.plain
  {:vs/lang true})

(def half-of 2)

(defn measure
  ([] (/ 1 half-of))
  ([a b] [(/ a b) (count "héllo")]))

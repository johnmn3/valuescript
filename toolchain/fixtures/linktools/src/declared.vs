(ns vs.macros {:vs/lang true})
(defn m-auto-par-min-size-set [n mode] (if (>= n 0) mode "-finite-num?"))

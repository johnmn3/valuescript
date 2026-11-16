;; RED 2 reproducer (gap_value_def_test, 5 failed on the probe pair). A rung compare / predicate (a vs.core/num-* row over
;; rung-typed operands) in VALUE position lowers to a raw 0/1; the frame boxed it with box_i32 (the int 0) because
;; jit_wasm.vs w6nb-call-hit? did not count the num-* rows, so the frame imported no r.bn / r.bb. Each line must print
;; the boolean, as Clojure does.
(def r1 (neg? 5))
(def r2 (let [b (zero? 5)] b))
(defn g9 [] (let [b (neg? 5)] b))
(defn f0 [] (< 5 3))
(def r10 (< 5 3))
(println "r1" (pr-str r1) (false? r1))
(println "r2" (pr-str r2) (false? r2) (str r2))
(println "g9" (pr-str (g9)) (false? (g9)))
(println "f0" (pr-str (f0)))
(println "r10" (pr-str r10))
(println "top" (pr-str (neg? 5)) (pr-str (= 5 3)) (pr-str (neg? -5)))

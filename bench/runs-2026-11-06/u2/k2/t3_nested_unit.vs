;; t3_nested_unit.vs — K2 fixture (e)1c: the array made in an OUTER future, the overwrite made in a future NESTED in
;; it, and the reader (`+`) in the outer one. Must print 5.0.
;; Why K2 releases into the OUTERMOST open unit (design.md §2 P3): released into the INNERMOST unit's root (the brief's
;; wording, :736), B1 would be freed at the nested future's end while the outer frame's `+` still holds it uncounted,
;; and the third argument's box could take its address: 7.0. The tag names the outermost unit, whose root outlives
;; the nested unit and every frame of the outer one.
(defn bump! [a] (aset a 0 (+ 0.25 (aget a 0))) 0.0)
(println @(future (let [a (object-array 1)]
                    (aset a 0 (+ 1.0 0.5))
                    (+ (aget a 0) @(future (bump! a)) (* 2.0 (aget a 0))))))

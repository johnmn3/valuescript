;; t3_in_unit.vs — K2 fixture (e)1b: T3's program run INSIDE a future's unit, its array made there. Must print 5.0.
;; This is the shape K2 changes: the array's data block carries the unit's tag, so bump!'s overwrite releases B1
;; into the unit's ROOT scope (tl_keep_rel bottom 2), not bump!'s own scope (bottom 0, which bump!'s close tosses
;; before `+` reads its first argument — b1/PLANS.md:497) and not the run's. The unit's root outlives every frame
;; inside the unit, `+`'s included, so B1 is intact when `+` reads it; it is freed at the unit's end.
(defn bump! [a] (aset a 0 (+ 0.25 (aget a 0))) 0.0)
(println @(future (let [a (object-array 1)]
                    (aset a 0 (+ 1.0 0.5))
                    (+ (aget a 0) (bump! a) (* 2.0 (aget a 0))))))

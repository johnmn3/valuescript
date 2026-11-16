(def b (reduce ^{:combiner +} + 0 (range 100000)))
(println b)

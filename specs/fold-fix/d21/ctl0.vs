(ns d21.ctl0)
(println "CTL0 hi")
(println "CTL0 seq" (vec (sequence (comp (map inc) (filter odd?)) [0 1 2 3 4 5 6 7 8 9])))
(println "CTL0-DONE")

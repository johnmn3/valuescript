(ns cc2.main)
(defn f [s] (.charCodeAt s 0))
(println "CC2" (.charCodeAt "abc" 1) (f "z") (.indexOf "hello" "l") (.substring "hello" 1 3))

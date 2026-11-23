(ns eh1.main (:require [eve.host :as eh]))
;; eve.host's defcore-written macros, used from another namespace (the macro route), and its locking
;; JVM Clojure 1.12.0 (clojure.core spellings of the same calls): EH1 2 [1 9 3] 7 :x true 3
(let [a (eh/int-array [1 2 3])
      v (eh/volatile! 5)
      at (atom 0)]
  (eh/aset a 1 9)
  (eh/vswap! v + 2)
  (eh/reset! at :x)
  (println "EH1" (eh/unsigned-bit-shift-right 131072 16) (vec a) @v @at
           (eh/compare-and-set! at :x :y)
           (eh/locking a (eh/alength a))))
